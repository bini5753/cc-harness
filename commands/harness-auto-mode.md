---
name: harness-auto-mode
description: 프로젝트 유형별 Auto Mode 환경을 구성합니다.
disable-model-invocation: true
---

# /harness auto-mode

프로젝트를 분석하여 Auto Mode 권한 프로파일을 생성하고 `.claude/settings.local.json`에 적용합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness auto-mode` 입력
- 처음 Auto Mode를 활성화하려 할 때
- `/harness auto-mode --dry-run`으로 미리보기 실행
- `/harness auto-mode --critique`로 현재 설정 검토 요청

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID와 유형을 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에서 프로젝트 유형(TYPE) 조회
4. TYPE이 없으면 기본값 "generic" 사용
```

### 2단계: 플랜 기능 확인

```bash
python3 automation/plan-capability-checker.py --check auto-mode
```

- `auto-mode` 기능이 현재 플랜에서 지원되지 않으면 즉시 종료
- 지원 여부와 제한 사항을 사용자에게 표시

**출력 예시:**
```
Auto Mode: 지원됨 (Max 20x)
주의: 현재 플랜에서 Auto Mode는 acceptEdits 기본 동작으로 작동합니다.
```

### 3단계: Auto Mode 프로파일 생성

```bash
python3 automation/auto-mode-generator.py --project-type $TYPE --json
```

- 프로젝트 유형에 맞는 `allow` / `deny` 패턴 목록 생성
- 보안 권고 사항 포함
- 생성 실패 시 에러 처리로 이동

**생성 항목:**
| 분류 | 설명 |
|------|------|
| `allow` | 자동 승인할 툴·패턴 목록 |
| `soft_deny` | 경고 후 진행할 패턴 목록 |
| `deny` | 항상 차단할 패턴 목록 |
| `hooks` | 권장 훅 설정 |

### 4단계: 생성된 설정 검증

```bash
sh automation/auto-mode-validator.sh validate $DIR
```

- 생성된 JSON 스키마 유효성 검사
- 필수 필드 누락 여부 확인
- 위험 패턴(예: `rm -rf /`) 화이트리스트 포함 여부 검사
- 검증 실패 시 에러 처리로 이동

### 5단계: 차단 패턴 분석 (--analyze-denied 또는 기존 로그 있을 시)

```bash
python3 automation/permission-denied-analyzer.py $PID --suggest
```

- 과거 세션에서 차단된 패턴 분석
- 불필요하게 차단된 패턴 → `allow` 이동 제안
- 반복 차단된 위험 패턴 → `deny` 강화 제안
- 분석 결과를 프로파일에 반영 제안으로 표시

### 6단계: settings.local.json 적용

```bash
# --dry-run: 미리보기만 (기본 동작)
python3 automation/apply-auto-mode.py \
  --profile "$GENERATED_PROFILE" \
  --target .claude/settings.local.json \
  --dry-run

# 사용자 승인 후 실제 적용
python3 automation/apply-auto-mode.py \
  --profile "$GENERATED_PROFILE" \
  --target .claude/settings.local.json
```

**보안 참고:**
- 항상 `settings.local.json`에만 적용 (커밋되지 않음)
- `settings.json`(팀 공유 파일)은 절대 수정하지 않음
- 기존 설정은 `.claude/settings.local.json.bak`으로 백업

### 7단계: 결과 요약 표시

```
=== Auto Mode 설정 완료: my-project ===

[환경]
  프로젝트 유형: web-app
  대상 파일: .claude/settings.local.json
  플랜: Max 20x (acceptEdits 모드)

[적용된 규칙]
  allow 패턴:  23개
  soft_deny:    4개
  deny 패턴:    7개

[검증 결과]
  스키마 검사:  통과
  위험 패턴:    없음
  백업 생성:    .claude/settings.local.json.bak

[차단 분석] (--analyze-denied)
  분석된 세션: 5개
  allow 이동 제안: 2개
  deny 강화 제안: 1개

적용하려면: /harness auto-mode --apply
현재는 dry-run 미리보기입니다.
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | dry-run 미리보기로 프로파일 생성 및 표시 |
| `--dry-run` | 파일 수정 없이 적용 결과 미리보기 |
| `--apply` | 실제로 settings.local.json에 적용 |
| `--json` | JSON 형식으로 출력 |
| `--critique` | 현재 Auto Mode 설정을 claude로 검토 |
| `--analyze-denied` | 과거 차단 패턴 분석 후 제안 포함 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 플랜 미지원 (`plan-capability-checker` 실패) | "현재 플랜에서 Auto Mode를 지원하지 않습니다" 안내 후 즉시 종료 |
| `auto-mode-generator.py` 실패 | 기본 프로파일 템플릿 사용 제안, 수동 설정 링크 표시 |
| `auto-mode-validator.sh` 검증 실패 | 실패 항목 상세 표시, 자동 수정 가능 항목은 수정 후 재검증 |
| `settings.local.json` 쓰기 권한 없음 | 파일 권한 확인 명령어 안내 (`chmod`, `chown`) |
| 기존 설정 충돌 | 충돌 항목 목록 표시, 병합/덮어쓰기/취소 선택 제시 |

## 연동 커맨드

- `/harness learn` — Auto Mode 차단 패턴을 학습하여 프로파일 개선
- `/harness audit` — 현재 Auto Mode 설정 감사
- `/harness propagate` — 변경된 Auto Mode 설정을 팀 프로파일에 전파
- `/harness rollback` — 이전 Auto Mode 설정으로 복원
- `/harness schedule` — 스케줄 작업의 Auto Mode 권한 설정
