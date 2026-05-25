---
name: harness-context
description: 현재 컨텍스트 예산을 분석하고 최적화를 제안합니다.
disable-model-invocation: true
---

# /harness context

컨텍스트 예산 분석 → 컴팩션 상태 확인 → 세션 브릿지 점검 → 최적화 제안을 수행합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness context` 입력
- `/harness audit`에서 컨텍스트 항목 상세 분석 시 내부 호출
- SessionStart 훅에서 자동 예산 체크 (경량 모드)

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
```

### 2단계: 컨텍스트 예산 분석

```bash
sh context/budget-analyzer.sh "$PROJECT_DIR" --json \
  --context-window $CONTEXT_WINDOW \
  --project-id "$PROJECT_ID"
```

`CONTEXT_WINDOW`는 `--context-window` 플래그로 지정하지 않으면 기본값 200000을 사용한다.

분석 결과를 컴포넌트별로 표시한다:

| 컴포넌트 | 토큰 (추정) | 비율 | 한도 | 상태 |
|----------|------------|------|------|------|
| CLAUDE.md | `$CLAUDE_MD_TOKENS` | `X.X%` | 3% | ✅/⚠️ |
| .claude/rules/ | `$RULES_TOKENS` | `X.X%` | 2% | ✅/⚠️ |
| MCP 스키마 | `$MCP_TOKENS` | `X.X%` | 5% | ✅/⚠️ |
| 스킬 설명 | `$SKILL_DESC_TOKENS` | `X.X%` | 2% | ✅/⚠️ |
| 하네스 커맨드 | `$HARNESS_CMD_TOKENS` | `X.X%` | 1% | ✅/⚠️ |
| **상시 점유 합계** | `$TOTAL_TOKENS` | `X.X%` | **10%** | ✅/⚠️/🔴 |
| **작업 가용** | `$WORK_TOKENS` | `X.X%` | — | — |

각 항목의 토큰 수는 실제 파일 크기로 추정한다 (1토큰 ≈ 4바이트).

### 3단계: 컴팩션 상태 확인

```bash
sh context/compact-manager.sh compact-status "$PROJECT_DIR" --json
```

다음 항목을 확인한다:

- **서킷 브레이커 상태**: 연속 실패 횟수가 임계치(3회)를 초과했는지 확인
- **마지막 컴팩션 시각**: 가장 최근 컴팩션 완료 타임스탬프
- **성공률**: 최근 10회 컴팩션 중 성공 비율
- **권장 조치**: `compact-manager.sh recommend`로 자동 도출

```bash
COMPACT_RECOMMEND=$(sh context/compact-manager.sh recommend "$PROJECT_DIR" --json)
```

권장 조치 분류:

| 상태 | 조건 | 조치 |
|------|------|------|
| 정상 | 성공률 ≥ 80%, 서킷 브레이커 미동작 | 현재 설정 유지 |
| 주의 | 성공률 50~80% 또는 마지막 컴팩션 > 24시간 | 수동 컴팩션 권장 |
| 경고 | 성공률 < 50% | 서킷 브레이커 리셋 + 원인 분석 |
| 비상 | 서킷 브레이커 동작 중 | 즉시 조치 필요, `/context` 실행 권장 |

### 4단계: 세션 브릿지 상태

```bash
sh context/session-bridge.sh status "$PROJECT_DIR" --json
```

다음 항목을 점검한다:

- **PROGRESS.md 존재 여부**: 프로젝트 진행 상태 파일 확인
- **SESSION-HANDOFF.md 존재 여부**: 세션 간 상태 전달 파일 확인
- **auto-memory 중복 확인**: auto-memory 파일과 PROGRESS.md 내용 중복 비율 분석

| 항목 | 상태 | 마지막 업데이트 |
|------|------|----------------|
| PROGRESS.md | ✅/❌ | `N시간 전` / 없음 |
| SESSION-HANDOFF.md | ✅/❌ | `N시간 전` / 없음 |
| auto-memory 중복 | 낮음/보통/높음 | — |

SESSION-HANDOFF.md가 없으면 세션 재시작 시 컨텍스트 손실 위험이 있음을 경고한다.

### 5단계: 최적화 제안 (--optimize 또는 기본 실행 시)

2~4단계의 분석 결과 JSON을 `context/optimize-suggestions.md` 프롬프트에 주입하여 자연어 최적화 제안을 생성한다.

```bash
# 분석 결과 JSON 수집
BUDGET_JSON=$(sh context/budget-analyzer.sh "$PROJECT_DIR" --json \
  --context-window $CONTEXT_WINDOW --project-id "$PROJECT_ID")
COMPACT_JSON=$(sh context/compact-manager.sh compact-status "$PROJECT_DIR" --json)
BRIDGE_JSON=$(sh context/session-bridge.sh status "$PROJECT_DIR" --json)

# 통합 JSON 생성 후 프롬프트 주입
# context/optimize-suggestions.md 참조
```

제안 우선순위 분류:

| 우선순위 | 조건 | 예시 |
|----------|------|------|
| **[Critical]** | 상시 점유 > 15% 또는 서킷 브레이커 동작 | MCP 서버 즉시 축소 필요 |
| **[Important]** | 상시 점유 10~15% 또는 성공률 < 50% | 사용하지 않는 MCP 서버 제거 |
| **[Recommended]** | 상시 점유 8~10% 또는 HANDOFF 파일 없음 | 규칙 파일 정리, HANDOFF 생성 |
| **[Info]** | 개선 가능한 여유 항목 | auto-memory 파일 통합 |

### 6단계: 히스토리 추이 분석

프로젝트별 컨텍스트 효율 기록을 읽어 추이를 표시한다:

```bash
# 읽기 경로: metrics/{project_id}/context-efficiency.json
HISTORY_FILE="$HARNESS_HOME/metrics/$PROJECT_ID/context-efficiency.json"
```

`context-efficiency.json`에는 날짜별 `total_pct` (상시 점유율) 기록이 저장된다.

표시 항목:
- 7일 전 vs 현재 변화량 (`↑` 악화 / `↓` 개선)
- 30일 평균 상시 점유율
- 최고점 및 최저점 (날짜 포함)
- 추이 방향 (개선 추세 / 정체 / 악화 추세)

히스토리 파일이 없으면 "첫 분석 — 이후 실행부터 추이가 기록됩니다"로 안내한다.

현재 분석 결과는 항상 `context-efficiency.json`에 추가 기록한다.

### 7단계: 결과 표시

```
=== 컨텍스트 분석: trading-bot ===

[예산]
  CLAUDE.md           ~1,200 토큰 (1.2%)  ✅
  .claude/rules/      ~800 토큰 (0.8%)    ✅
  MCP 스키마 (3서버)   ~4,500 토큰 (4.5%) ✅
  스킬 설명            ~800 토큰 (0.8%)    ✅
  하네스 커맨드        ~600 토큰 (0.6%)    ✅
  ─────────────────────────────────────────
  상시 점유 합계:      ~7,900 토큰 (7.9%) ✅
  작업 가용:           ~192,100 토큰 (92.1%)

[컴팩션]
  마지막 컴팩션: 2시간 전  |  성공률: 90%
  서킷 브레이커: 미동작
  상태: 정상

[세션 브릿지]
  PROGRESS.md:        ✅ 존재 (3시간 전 업데이트)
  SESSION-HANDOFF.md: ✅ 존재 (1시간 전 생성)
  auto-memory 중복:   낮음

[최적화 제안]
  1. [Important] MCP 서버 축소 가능
               현재 3서버 4,500토큰 → 2서버 3,000토큰 목표 (1.5%p 절감)
  2. [Info]     auto-memory 파일 정리 권장
               중복 내용을 PROGRESS.md로 통합하면 ~200토큰 절감

[추이]
  7일 전: 8.5% → 현재: 7.9%  (개선 ↓0.6%p)
  30일 평균: 8.1%  |  최고: 9.2% (3일 전)  |  최저: 7.9% (오늘)
  추세: 개선 중 📉

💡 /context (내장)는 현재 세션 실시간 사용률·파일 목록 분석,
   /harness context는 프로젝트별 히스토리·추이 분석입니다.
```

**`--json` 플래그 사용 시:**

모든 섹션을 단일 JSON 객체로 출력한다. 키 구조: `{ "project_id", "budget", "compaction", "session_bridge", "suggestions", "history" }`.

**`--history` 플래그 사용 시:**

6단계 히스토리 추이만 출력하고 나머지 단계는 건너뛴다.

**SessionStart 경량 모드 (내부 호출):**

2단계(예산 분석)만 실행하고, 상시 점유율이 임계치(기본 12%)를 초과할 때만 경고를 출력한다. 결과는 표준 출력으로 반환한다.

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | 예산 분석 + 컴팩션 + 세션 브릿지 + 최적화 제안 전체 실행 |
| `--optimize` | (없음)과 동일. 명시적으로 최적화 제안 포함 |
| `--json` | JSON 형식으로 전체 결과 출력 |
| `--context-window <size>` | 컨텍스트 윈도우 크기 지정 (기본값: 200000) |
| `--history` | 히스토리 추이 분석만 표시 (다른 단계 스킵) |
| `--dry-run` | 최적화 제안만 표시하고 레지스트리 기록은 생략 (메트릭 저장 없음) |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | "`/harness init`을 먼저 실행하세요" 안내 후 종료 |
| `budget-analyzer.sh` 실패 | 파일 접근 권한 확인 안내, 나머지 단계는 계속 실행 |
| `compact-manager.sh` 실패 | 컴팩션 상태 표시 생략, "[컴팩션] 상태 조회 실패" 경고 표시 |
| `session-bridge.sh` 실패 | 세션 브릿지 표시 생략, "[세션 브릿지] 상태 조회 실패" 경고 표시 |
| `context-efficiency.json` 없음 | "첫 분석 — 이후 실행부터 추이가 기록됩니다" 안내 후 신규 파일 생성 |
| `context-efficiency.json` 쓰기 실패 | 화면 출력은 정상 완료, "히스토리 기록 실패: [경로]" 경고 표시 |
| `--context-window` 값이 숫자가 아닌 경우 | "올바른 정수값을 입력하세요 (예: --context-window 200000)" 안내 후 기본값 사용 |

## 연동 커맨드

- `/harness audit` — 하네스 전체 감사 (컨텍스트 항목에서 `/harness context` 내부 호출)
- `/harness learn` — 세션 메트릭 수집 및 분석 (컨텍스트 히스토리 데이터 활용)
- `/harness propagate` — 최적화 제안을 update-queue에 추가 후 전파
- `/harness schedule` — 정기적 컨텍스트 분석 스케줄 설정

## /context 내장 명령어와의 역할 분담

| 항목 | `/context` (Claude 내장) | `/harness context` |
|------|-------------------------|--------------------|
| 분석 대상 | 현재 세션 실시간 상태 | 프로젝트별 히스토리 |
| 표시 내용 | 현재 세션 사용률, 로드된 파일 목록 | 예산 구성, 컴팩션 추이, 최적화 제안 |
| 히스토리 | 없음 (세션 단위) | 있음 (날짜별 기록) |
| 호출 주체 | 사용자 직접 | 사용자, 훅, audit 내부 |
| 경량 모드 | 없음 | SessionStart 훅용 경량 모드 지원 |

두 커맨드는 상호 보완적이다. 세션 중 실시간 사용률을 확인하려면 `/context`를, 프로젝트 장기 추이와 구조적 최적화를 검토하려면 `/harness context`를 사용한다.
