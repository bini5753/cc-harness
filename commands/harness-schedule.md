---
name: harness-schedule
description: /loop 프리셋과 Scheduled Tasks를 구성합니다.
disable-model-invocation: true
---

# /harness schedule

프로젝트 유형에 맞는 스케줄링 프리셋을 생성하고, Cloud Tasks / Desktop / `/loop` 중 최적 전략을 선택하여 적용합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness schedule` 입력
- 반복 작업 자동화가 필요할 때
- `/harness schedule --type loop`으로 loop 프리셋만 설정
- `/harness schedule --apply <preset_name>`으로 특정 프리셋 즉시 적용

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID와 유형을 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에서 프로젝트 유형(TYPE) 및 기존 스케줄 조회
```

### 2단계: 플랜 스케줄링 기능 확인

```bash
python3 automation/plan-capability-checker.py --check scheduling --json
```

- 현재 플랜에서 사용 가능한 스케줄링 기능 목록 조회
- 결과에 따라 제안 전략이 달라짐

**플랜별 가용 기능:**
| 기능 | Max 5x | Max 20x | Enterprise |
|------|--------|---------|-----------|
| `/loop` | 가능 | 가능 | 가능 |
| Desktop 알림 | 불가 | 가능 | 가능 |
| Cloud Tasks | 불가 | 가능 | 가능 |
| 배경 에이전트 | 불가 | 가능 | 가능 |

### 3단계: 스케줄링 프리셋 생성

```bash
python3 automation/schedule-generator.py --project-type $TYPE --json
```

- 프로젝트 유형별 권장 프리셋 목록 생성
- 각 프리셋에 대해 트리거 조건, 실행 내용, 예상 토큰 수 포함

**프리셋 예시:**
| 프리셋 이름 | 트리거 | 실행 내용 |
|------------|--------|---------|
| `daily-lint` | 매일 09:00 | 코드 린트 + 자동 수정 |
| `weekly-audit` | 매주 월 08:00 | 의존성 감사 + 보안 스캔 |
| `ci-watch` | PR 이벤트 | CI 실패 자동 수정 |
| `loop-monitor` | 10분 간격 | 빌드 상태 모니터링 |

### 4단계: 비용 추정

```bash
python3 automation/cost-estimator.py \
  --presets "$PRESETS_JSON" \
  --model sonnet \
  --json
```

- 각 프리셋의 예상 일일/월간 비용 계산
- 모델별(Haiku / Sonnet / Opus) 비용 비교
- 현재 월 예산 대비 비율 표시

**비용 추정 표:**
```
프리셋             | 모델    | 일일 실행 | 예상 일 비용
daily-lint        | sonnet  | 1회       | ~$0.12
weekly-audit      | haiku   | 0.14회    | ~$0.02
ci-watch          | sonnet  | 가변      | ~$0.08
loop-monitor      | haiku   | 144회     | ~$0.05
────────────────────────────────────────────
합계 예상 일 비용:                   ~$0.27
```

### 5단계: 스케줄링 전략 결정 트리 표시

```
스케줄링 3종 비교:

┌─────────────────┬──────────────────┬──────────────────┬──────────────────┐
│ 항목            │ Cloud Tasks      │ Desktop (알림)   │ /loop            │
├─────────────────┼──────────────────┼──────────────────┼──────────────────┤
│ 실행 환경       │ 클라우드 원격    │ 로컬 백그라운드  │ 현재 세션 내     │
│ 플랜 요구       │ Max 20x+         │ Max 20x+         │ 모든 플랜        │
│ 세션 독립성     │ 완전 독립        │ 세션 종료 후     │ 세션 종속        │
│ Auto Mode       │ 필수             │ 권장             │ 선택             │
│ 비용 청구       │ 별도 크레딧      │ 기존 크레딧      │ 기존 크레딧      │
│ 적합한 작업     │ 대용량 배치      │ 반복 모니터링    │ 단기 반복        │
│ 10분 타임아웃   │ 없음             │ 없음             │ 없음             │
└─────────────────┴──────────────────┴──────────────────┴──────────────────┘

권장 전략 (프로젝트 유형: $TYPE):
→ CI/CD 연동: Cloud Tasks
→ 코드 품질 모니터링: Desktop
→ 빠른 반복 작업: /loop
```

### 6단계: 선택된 프리셋 적용

```bash
# 커맨드로 등록 (loop 타입)
python3 automation/schedule-applier.py \
  --preset "$PRESET_NAME" \
  --type loop \
  --register-command

# Cloud Tasks로 등록
python3 automation/schedule-applier.py \
  --preset "$PRESET_NAME" \
  --type cloud \
  --json

# Desktop 스케줄러 등록 (지침 표시)
python3 automation/schedule-applier.py \
  --preset "$PRESET_NAME" \
  --type desktop \
  --show-instructions
```

- `--dry-run`: 등록 없이 명령어만 표시
- 실제 적용은 사용자 승인 후 실행

### 7단계: 결과 요약 표시

```
=== 스케줄링 설정 완료: my-project ===

[프리셋 현황]
  생성된 프리셋: 4개
  적용된 프리셋: 2개 (daily-lint, loop-monitor)
  보류 중:       2개 (weekly-audit, ci-watch)

[예상 비용]
  일 예상 비용:  ~$0.17
  월 예상 비용:  ~$5.10
  권장 모델:     haiku (비용 최적화)

[스케줄링 전략]
  daily-lint   → /loop (10분 간격)
  loop-monitor → Desktop 알림

[권장 사항]
  1. ci-watch는 Cloud Tasks 사용 권장 (세션 독립 필요)
  2. weekly-audit에 Haiku 모델 사용으로 비용 절감 가능
  3. loop 실행 횟수 제한 설정 권장 (--max-iterations 10)

적용 완료: /harness learn으로 실행 후 효율 분석 가능
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | 전체 스케줄링 프리셋 생성 및 전략 표시 |
| `--type <loop\|desktop\|all>` | 특정 스케줄링 유형만 처리 |
| `--json` | JSON 형식으로 출력 |
| `--dry-run` | 등록 없이 적용 결과 미리보기 |
| `--apply <preset_name>` | 지정한 프리셋 즉시 적용 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 플랜 미지원 기능 요청 | 지원되는 기능만 표시, 미지원 기능은 플랜 업그레이드 안내 |
| `schedule-generator.py` 실패 | 기본 범용 프리셋 제공, 수동 설정 예시 표시 |
| `cost-estimator.py` 실패 | 비용 추정 생략 후 프리셋 목록만 표시, 경고 표시 |
| `schedule-applier.py` 등록 실패 | 실패 원인 표시, 수동 등록 명령어 제공 |
| 기존 프리셋 충돌 | 기존 프리셋 목록 표시, 덮어쓰기/병합/취소 선택 제시 |

## 연동 커맨드

- `/harness learn` — 스케줄 실행 후 토큰 효율 분석
- `/harness auto-mode` — 스케줄 작업에 필요한 Auto Mode 권한 설정
- `/harness audit` — 현재 스케줄 설정 감사
- `/harness cost` — 스케줄링으로 인한 비용 상세 분석
- `/harness remote` — 원격 제어와 스케줄 연동 설정
