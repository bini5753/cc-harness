---
name: harness-catchup
description: 세션 간 상태를 복원하고 작업을 재개합니다.
disable-model-invocation: true
---

# /harness catchup

이전 세션 상태를 복원하여 작업 연속성을 보장합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness catchup` 입력
- SessionStart 훅에서 자동 호출 (경량 모드 — git 상태 + PROGRESS.md 다음 태스크만)
- 새 세션 시작 시 PROGRESS.md가 존재하면 하네스가 자동 안내

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 "/harness init을 먼저 실행하세요"로 안내 후 종료
```

`PROJECT_DIR`은 `.claude/harness-project-id`가 위치한 디렉토리, `HARNESS_HOME`은 `~/.harness`로 한다.

### 2단계: Git 상태 파악

```bash
git -C "$PROJECT_DIR" status --short
git -C "$PROJECT_DIR" diff --stat HEAD
git -C "$PROJECT_DIR" log --oneline -5
```

수집 항목:
- **현재 브랜치**: `git rev-parse --abbrev-ref HEAD`
- **수정된 파일 수**: `git status --short`의 라인 수
- **마지막 커밋 해시 및 메시지**: `git log -1 --pretty="%h %s"`
- **마지막 커밋 이후 변경 파일**: `git diff --stat HEAD`
- **스테이징되지 않은 변경사항 존재 여부**

git 저장소가 아닌 디렉토리면 "[Git] 저장소 없음" 상태로 표시하고 다음 단계로 진행한다.

### 3단계: PROGRESS.md 로드

```bash
PROGRESS_FILE="$PROJECT_DIR/PROGRESS.md"
```

PROGRESS.md가 있으면 다음을 파싱한다:

- **다음 미완료 태스크 식별**: `🔨` (진행 중) 또는 `❌` (미완료) 마커가 붙은 첫 번째 항목
- **마지막 세션 시각**: 파일 마지막 수정 타임스탬프 (`stat -f "%Sm" -t "%Y-%m-%d %H:%M"` 또는 `stat -c "%y"`)
- **전체 진행률**: 완료(`✅`) 항목 수 / 전체 항목 수 비율 (%)
- **현재 Phase 또는 마일스톤**: `## Phase` 또는 `## Milestone` 헤더에서 추출

PROGRESS.md가 없으면 "[진행 상태] PROGRESS.md 없음 — `/harness audit`으로 초기 설정을 확인하세요"로 안내하고 다음 단계로 진행한다.

### 4단계: SESSION-HANDOFF.md 로드

```bash
sh context/session-bridge.sh load-session "$PROJECT_DIR" --json
```

SESSION-HANDOFF.md에서 다음 항목을 추출한다:

- **이번 세션에서 할 일**: `## 다음 세션 할 일` 또는 `## Next Session` 섹션
- **이전 세션 완료 내용**: `## 이전 세션 완료` 또는 `## Last Session` 섹션
- **주의사항**: `## 주의사항` 또는 `## Notes` 섹션
- **관련 파일 목록**: `## 관련 파일` 또는 `## Files` 섹션

SESSION-HANDOFF.md가 없으면 "[세션 핸드오프] 파일 없음 — 컨텍스트 손실 위험이 있습니다. `/harness context`를 실행하여 세션 브릿지를 점검하세요"로 경고한다.

### 5단계: watchPaths 변경 감지

세션 시작 시 마지막 커밋 또는 마지막 세션 이후 다음 파일들의 변경 여부를 확인한다:

| 파일 | 변경 감지 시 안내 메시지 |
|------|------------------------|
| `package.json` | `npm install` 또는 `yarn install` 필요 여부 확인 |
| `requirements.txt` | `pip install -r requirements.txt` 필요 여부 확인 |
| `pyproject.toml` | `pip install -e .` 또는 `poetry install` 필요 여부 확인 |
| `.env` | 환경변수 변경사항 확인 후 재로드 권장 |
| `tsconfig.json` | TypeScript 설정 변경 — 빌드 재확인 권장 |

변경 감지는 `git diff HEAD -- <파일>` 또는 파일 수정 시각으로 판단한다. 감지된 항목만 `⚠️` 경고로 표시한다.

### 6단계: 현재 상태 스모크 테스트 (빌드 가능 여부 확인)

프로젝트 유형에 따라 30초 이내의 빠른 빌드 확인을 실행한다:

```bash
sh context/smoke-test.sh "$PROJECT_DIR" --timeout 30 --json
```

프로젝트 유형별 스모크 테스트:

| 프로젝트 유형 | 테스트 명령 |
|--------------|-------------|
| Node.js | `node --check $(git ls-files '*.js' '*.ts' | head -5)` |
| Python | `python3 -m py_compile $(git ls-files '*.py' | head -5)` |
| TypeScript | `tsc --noEmit 2>&1 | head -20` |
| 기타 | 스킵 (파일 존재 여부 확인만) |

`--brief` 플래그 사용 시 또는 SessionStart 경량 모드에서는 이 단계를 건너뛴다.

스모크 테스트 실패 시: "[스모크 테스트] 빌드 오류 감지됨 — 재개 전 확인 권장"으로 경고하고 계속 진행한다.

### 7단계: 컨텍스트 복원 출력

```
📋 세션 복원: trading-bot

[이전 세션]
  종료: 2026-04-03 14:30 (약 14시간 전)
  완료: Binance REST API 인증 구현

[다음 할 일]
  우선순위: WebSocket 스트리밍 연결 🔨
  미완료 항목: 3개  |  진행률: 67% (8/12 완료)

[변경 감지]
  ⚠️ package.json이 변경되었습니다 (npm install 필요 여부 확인)

[관련 파일]
  - src/api/binance_auth.py (완료)
  - src/api/binance_ws.py (미완성)

[Git 상태]
  브랜치: feature/binance
  마지막 커밋: a1b2c3d "REST API 인증 모듈 완성"
  마지막 커밋 이후: 2개 파일 수정

[스모크 테스트]
  상태: ✅ 정상 (28초)
```

**`--brief` 플래그 사용 시:**

```
📋 trading-bot | 브랜치: feature/binance | 다음: WebSocket 스트리밍 연결 | 진행률: 67%
```

**`--json` 플래그 사용 시:**

모든 섹션을 단일 JSON 객체로 출력한다. 키 구조:
```json
{
  "project_id": "trading-bot",
  "last_session": { "ended_at": "...", "completed": "..." },
  "next_task": { "description": "...", "remaining_count": 3, "progress_pct": 67 },
  "watch_paths": [{ "file": "package.json", "changed": true, "message": "..." }],
  "related_files": [{ "path": "...", "status": "..." }],
  "git": { "branch": "...", "last_commit": "...", "changed_files": 2 },
  "smoke_test": { "passed": true, "elapsed_seconds": 28 }
}
```

**SessionStart 경량 모드 (내부 호출):**

1단계(프로젝트 식별), 2단계(git 상태), 3단계(PROGRESS.md) 만 실행한다. 4~6단계는 건너뛴다. 결과를 한 줄 요약으로 출력하고 종료한다.

```
📋 trading-bot: 다음 태스크 — WebSocket 스트리밍 연결 | 브랜치: feature/binance | 변경: 2개 파일
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | 전체 복원 (1~7단계 모두 실행) |
| `--since <session_id>` | 특정 세션 ID 이후의 변경사항만 복원 |
| `--json` | JSON 형식으로 전체 결과 출력 |
| `--brief` | 한 줄 요약만 출력 (스모크 테스트 스킵) |
| `--skip-smoke` | 스모크 테스트 단계 건너뜀 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | "`/harness init`을 먼저 실행하세요" 안내 후 종료 |
| PROGRESS.md 없음 | "[진행 상태] PROGRESS.md 없음" 경고 후 나머지 단계 계속 실행 |
| SESSION-HANDOFF.md 없음 | "[세션 핸드오프] 파일 없음 — 컨텍스트 손실 위험" 경고 후 나머지 단계 계속 실행 |
| `session-bridge.sh load-session` 실패 | "[세션 핸드오프] 로드 실패: [오류 메시지]" 경고 후 해당 섹션 표시 생략, 나머지 단계 계속 실행 |
| git 저장소 아님 | "[Git] 저장소 없음" 표시 후 다음 단계 계속 실행 |
| 스모크 테스트 실패 | "[스모크 테스트] 빌드 오류 감지됨" 경고 후 계속 진행, 종료하지 않음 |
| `--since <session_id>` 해당 세션 없음 | "[세션] session_id를 찾을 수 없습니다. 전체 복원으로 대체합니다" 안내 후 전체 복원 실행 |

## 연동 커맨드

- `/harness context` — 컨텍스트 예산 및 세션 브릿지 상세 점검
- `/harness audit` — 하네스 전체 감사 (catchup은 세션 연속성 특화)
- `/harness learn` — 세션 메트릭 수집 및 개선 제안 (Stop 훅에서 자동 호출)
- `/harness propagate` — 세션 간 수집된 개선 제안을 실제 하네스에 적용

## auto-memory 연계

`auto-memory`가 활성화된 프로젝트에서 `/harness catchup`은 다음을 추가로 수행한다:

- auto-memory 파일 목록을 확인하여 PROGRESS.md 및 SESSION-HANDOFF.md와 **중복 항목** 감지
- 중복 비율이 높으면 "[auto-memory] PROGRESS.md와 중복 내용이 많습니다. `/harness context`로 통합을 검토하세요" 안내
- auto-memory 파일에 기록된 마지막 작업 힌트가 있으면 `[다음 할 일]` 섹션에 보조 항목으로 표시

```
[다음 할 일]
  우선순위: WebSocket 스트리밍 연결 🔨
  미완료 항목: 3개  |  진행률: 67%
  (auto-memory) 힌트: binance_ws.py L42 reconnect 로직 미구현
```
