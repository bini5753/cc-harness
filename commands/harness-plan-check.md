---
name: harness-plan-check
description: 현재 플랜에서 사용 가능한 Claude Code 기능을 확인합니다.
disable-model-invocation: true
---

# /harness plan-check

현재 Claude Code 플랜에서 사용 가능한 기능을 확인하고, 사용 불가 기능의 대안을 제안합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness plan-check` 입력
- 특정 기능 사용 전 플랜 지원 여부를 확인할 때
- `/harness plan-check --suggest`으로 대안 제안 포함 실행 시

## 실행 흐름

### 1단계: 플랜 감지

```bash
python3 automation/plan-capability-checker.py \
  --detect \
  --json
```

감지 방법 (우선순위 순):
1. `--plan <플랜>` 옵션으로 명시적 지정
2. `.claude/harness-profile.json`의 `plan` 필드
3. 환경 변수 `CLAUDE_PLAN`
4. 감지 불가 시 `Pro` 플랜으로 가정 후 안내

### 2단계: 기능 가용 여부 확인

```bash
python3 automation/plan-capability-checker.py \
  --plan $PLAN \
  --check-all \
  --json
```

**플랜별 기능 가용 테이블:**

| 기능 | Free | Pro | Team | Business | Enterprise | Max 5x | Max 20x |
|------|------|-----|------|----------|------------|--------|---------|
| Auto Mode (acceptEdits) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Auto Mode (전체 자동화) | — | — | — | — | — | ✓ | ✓ |
| Background Agents | — | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| Cloud Tasks | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Cloud Auto-Fix | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Agent Teams (Opus) | — | — | — | — | — | — | ✓ |
| Code Review (내장) | — | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| MCP Connectors | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| 1M 컨텍스트 | — | — | — | — | — | ✓ | ✓ |

`--check <기능>` 옵션으로 특정 기능만 확인:
```bash
python3 automation/plan-capability-checker.py \
  --plan $PLAN \
  --check "auto-mode" \
  --json
```

### 3단계: 사용 불가 기능 대안 제안

`--suggest` 옵션 또는 사용 불가 기능이 1개 이상일 때 대안을 제안한다:

**대안 매핑:**

| 사용 불가 기능 | 하네스 대안 |
|---------------|------------|
| Auto Mode 전체 자동화 | `acceptEdits` 기본값 설정 + 코드에 플랜 분기 로직 구현 |
| Background Agents | `/harness loop` 로 로컬 반복 작업 대체 |
| Agent Teams (Opus) | 단일 에이전트 + `/harness loop` 조합 |
| 내장 Code Review | 커스텀 `code-reviewer` 에이전트로 대체 |
| 1M 컨텍스트 | 컴팩션 전략 강화 + `/harness learn` 으로 최적화 |

### 4단계: 하네스 구성 영향 분석

현재 플랜이 하네스 동작에 미치는 영향을 분석한다:

```bash
python3 automation/plan-capability-checker.py \
  --plan $PLAN \
  --harness-impact \
  --profile .claude/harness-profile.json \
  --json
```

**분석 항목:**
- 현재 프로파일에서 플랜 미지원 기능을 사용하고 있는지 확인
- 미지원 기능이 활성화된 경우 경고 및 대안 설정 제안
- 하네스 기능 중 현재 플랜에서 완전히 동작하는 항목과 제한된 항목 구분

### 5단계: 요약 표시

```
=== 플랜 기능 확인: trading-bot ===

감지된 플랜: Pro

[사용 가능한 기능] (6/9)
  ✓ Auto Mode (acceptEdits)
  ✓ Cloud Tasks
  ✓ Cloud Auto-Fix
  ✓ MCP Connectors
  ✓ /harness loop (로컬 반복)
  ✓ 커스텀 code-reviewer 에이전트

[사용 불가 기능] (3/9)
  ✗ Auto Mode 전체 자동화  → acceptEdits + 플랜 분기 로직으로 대체
  ✗ Background Agents      → /harness loop 로 대체 가능
  ✗ 1M 컨텍스트            → 컴팩션 전략으로 최적화 가능

[하네스 구성 영향]
  ⚠ harness-profile.json의 auto_mode.full_auto 설정이 현재 플랜에서 동작하지 않음
    → 권장: auto_mode.accept_edits = true 로 변경

[다음 단계]
  /harness plan-check --suggest 로 대안 설정 자동 적용 가능
  플랜 업그레이드: https://claude.ai/upgrade
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--plan <플랜>` | 플랜 명시: `free` / `pro` / `team` / `business` / `enterprise` / `max-5x` / `max-20x` |
| `--check <기능>` | 특정 기능만 확인: `auto-mode`, `background-agents`, `cloud-tasks`, `code-review`, `mcp`, `1m-context`, `agent-teams`, `cloud-auto-fix`, `accept-edits` |
| `--suggest` | 사용 불가 기능에 대한 대안 설정을 제안하고 자동 적용 옵션 제공 |
| `--json` | JSON 형식으로 결과 출력 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 플랜 감지 실패 | `Pro` 플랜으로 가정 + `--plan` 옵션으로 명시 권장 안내 |
| `plan-capability-checker.py` 실패 | 내장 정적 테이블로 폴백하여 결과 출력 + 스크립트 오류 경고 |
| 알 수 없는 플랜 값 | 유효한 플랜 목록 출력 + 재입력 안내 |
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |

## 연동 커맨드

- `/harness auto-fix` — Cloud Auto-Fix 워크플로우 설정
- `/harness cloud-schedule` — Cloud Scheduled Tasks 프리셋 설정
- `/harness audit` — 현재 하네스 전체 상태 감사
- `/harness learn` — 세션 메트릭 수집 및 하네스 개선 제안
- `/harness ci-status` — CI/CD 및 Cloud Tasks 연동 상태 확인
