# Phase 1: 기반 구축 (스킬 뼈대 + 레지스트리) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** cc-harness의 SKILL.md(진입점), 22개 슬래시 커맨드(스텁), Harness Registry(디렉토리 구조 + 읽기/쓰기 유틸리티), Guardrail Registry, 각종 Store 초기화, 핵심 유틸리티(context-budget.py, cost-tracker.py, migrate.py)를 구축하여 이후 Phase들의 토대를 만든다.

**Architecture:** cc-harness는 Claude Code 스킬로 동작한다. SKILL.md가 진입점이며, `/harness <subcommand>` 형태의 22개 커맨드가 각 기능을 제공한다. 모든 프로젝트 데이터는 `~/.claude/harness-registry/`에 JSON 형태로 저장되며, `core/registry.sh`가 flock 기반 파일 잠금으로 동시 접근을 제어한다. 복잡한 JSON 로직은 Python, 단순 파일 조작은 POSIX 쉘로 분리한다.

**Tech Stack:** POSIX Shell (sh), Python 3, jq, flock

---

## File Structure

```
cc-harness/
├── SKILL.md                              # 스킬 진입점 (트리거 조건, 전체 흐름)
├── core/
│   ├── registry.sh                       # 레지스트리 읽기/쓰기 + flock 잠금
│   ├── context-budget.py                 # 컨텍스트 예산 계산
│   ├── cost-tracker.py                   # 비용 추적
│   ├── migrate.py                        # 레지스트리 스키마 마이그레이션
│   └── guardrail-resolver.py             # 가드레일 규칙 조회/매칭
├── commands/
│   ├── harness-init.md                   # /harness init
│   ├── harness-audit.md                  # /harness audit
│   ├── harness-scout.md                  # /harness scout
│   ├── harness-propagate.md              # /harness propagate
│   ├── harness-learn.md                  # /harness learn
│   ├── harness-context.md                # /harness context
│   ├── harness-catchup.md                # /harness catchup
│   ├── harness-rollback.md               # /harness rollback
│   ├── harness-export.md                 # /harness export
│   ├── harness-import.md                 # /harness import
│   ├── harness-parallel.md               # /harness parallel
│   ├── harness-cost.md                   # /harness cost
│   ├── harness-ci-setup.md               # /harness ci-setup
│   ├── harness-auto-mode.md              # /harness auto-mode
│   ├── harness-schedule.md               # /harness schedule
│   ├── harness-remote.md                 # /harness remote
│   ├── harness-auto-fix.md               # /harness auto-fix
│   ├── harness-cloud-schedule.md         # /harness cloud-schedule
│   ├── harness-plan-check.md             # /harness plan-check
│   ├── harness-ci-status.md              # /harness ci-status
│   ├── harness-migrate.md                # /harness migrate
│   └── harness-uninstall.md              # /harness uninstall
├── profiles/
│   └── base.json                         # 공통 기반 프로파일 템플릿
└── tests/
    ├── test-registry.sh                  # 레지스트리 I/O 스모크 테스트
    ├── test-guardrails.sh                # 가드레일 스모크 테스트
    ├── test-context-budget.sh            # 컨텍스트 예산 스모크 테스트
    ├── test-cost-tracker.sh              # 비용 추적 스모크 테스트
    └── test-migrate.sh                   # 마이그레이션 스모크 테스트
```

**Harness Registry (초기화 대상):**
```
~/.claude/harness-registry/
├── schema-version.json
├── current-stack.json
├── guardrails/
│   ├── global-rules.json               # R01~R07
│   ├── type-rules/                     # (빈 디렉토리)
│   └── custom-rules/                   # (빈 디렉토리)
├── projects/                           # (빈 디렉토리)
├── profiles/
│   ├── base.json
│   ├── defaults/                       # (빈 디렉토리, Phase 2에서 채움)
│   └── custom/                         # (빈 디렉토리)
├── scout-history/                      # (빈 디렉토리)
├── update-queue/                       # (빈 디렉토리)
├── snapshots/                          # (빈 디렉토리)
├── metrics/                            # (빈 디렉토리)
├── security/
│   ├── injection-patterns.json
│   ├── audit-log.jsonl
│   └── trusted-sources.json
├── ci-templates/
│   ├── github-actions/                 # (빈 디렉토리)
│   ├── gitlab-ci/                      # (빈 디렉토리)
│   ├── pre-commit/                     # (빈 디렉토리)
│   └── auto-fix/                       # (빈 디렉토리)
├── auto-mode/
│   ├── defaults-cache.json
│   └── type-presets/                   # (빈 디렉토리)
├── schedules/
│   └── type-presets/                   # (빈 디렉토리)
├── cloud-tasks/
│   ├── type-presets/                   # (빈 디렉토리)
│   └── prompt-templates/              # (빈 디렉토리)
├── plan-capabilities/
│   └── capability-map.json
└── changelog.md
```

---

### Task 1: SKILL.md 작성 (스킬 진입점)

**Files:**
- Create: `SKILL.md`

- [ ] **Step 1: SKILL.md 작성**

```markdown
---
name: cc-harness
description: 자동 진화형 하네스 관리 시스템. /harness 커맨드로 Claude Code 환경(CLAUDE.md, 훅, 에이전트, 퍼미션, 가드레일)을 자동 구성/최적화/학습한다.
trigger: "/harness"
---

# cc-harness

자동 진화형 하네스 관리 시스템.

## 트리거 조건
- 사용자가 `/harness <subcommand>`를 입력하면 해당 커맨드 실행
- 지원 커맨드: init, audit, scout, propagate, learn, context, catchup, rollback, export, import, parallel, cost, ci-setup, auto-mode, schedule, remote, auto-fix, cloud-schedule, plan-check, ci-status, migrate, uninstall

## 전제 조건
- `jq` 설치 필요 (미설치 시 안내 출력)
- `python3` 설치 필요
- Harness Registry가 `~/.claude/harness-registry/`에 존재해야 함 (미존재 시 `/harness init`에서 자동 생성)

## 전체 흐름
1. `/harness init "프로젝트 설명"` → 프로파일링 → 하네스 자동 구성 → 프리플라이트
2. `/harness audit` → 현재 하네스 갭 분석 → 보강 제안
3. `/harness scout` → 새 도구/방법론 탐색 → eval 검증
4. `/harness propagate` → 승인된 업데이트 전파
5. `/harness learn` → 세션 메트릭 수집 → 자동 개선
6. `/harness context` → 컨텍스트 예산 분석 → 최적화 제안
7. `/harness catchup` → 세션 간 상태 복원
8. `/harness rollback [snapshot-id]` → 스냅샷 기반 복원
9. `/harness export` → 하네스 설정 내보내기
10. `/harness import <패키지>` → 하네스 설정 가져오기
11. `/harness parallel "작업 설명"` → 병렬 실행 계획
12. `/harness cost` → 비용 분석 → 최적화 제안
13. `/harness ci-setup` → CI/CD 파이프라인 구성
14. `/harness auto-mode` → Auto Mode 환경 구성
15. `/harness schedule` → /loop 프리셋 + Scheduled Tasks
16. `/harness remote` → Remote Control 설정 가이드
17. `/harness auto-fix` → Cloud Auto-Fix 설정
18. `/harness cloud-schedule` → Cloud Scheduled Tasks 프리셋
19. `/harness plan-check` → 플랜 기능 가용성 확인
20. `/harness ci-status` → CI/CD 파이프라인 상태 확인
21. `/harness migrate` → 레지스트리 스키마 마이그레이션
22. `/harness uninstall` → 프로젝트에서 cc-harness 제거

## 의존성 체크
모든 커맨드 실행 전에 확인:
1. `command -v jq` → 실패 시: "jq가 필요합니다. brew install jq 또는 apt-get install jq로 설치하세요."
2. `command -v python3` → 실패 시: "python3이 필요합니다."
3. `~/.claude/harness-registry/schema-version.json` 존재 여부 → 미존재 시: init 외 커맨드에서 "먼저 /harness init을 실행하세요." 안내

## 외부 연계
- Superpowers: 작업 방법론 위임 (TDD, 코드리뷰, 브레인스토밍 영역 침범 금지)
- ai-project-system: 프로젝트 관리 위임 (init 완료 후 자동 트리거)
- skill-creator: Scout 발견 도구 eval 검증
```

- [ ] **Step 2: SKILL.md가 유효한지 확인**

Run: `head -5 SKILL.md`
Expected: frontmatter가 올바르게 포함됨

- [ ] **Step 3: Commit**

```bash
git add SKILL.md
git commit -m "feat: add SKILL.md entry point with trigger conditions and command list"
```

---

### Task 2: jq 의존성 체크 유틸리티 + core/registry.sh 작성

**Files:**
- Create: `core/registry.sh`

- [ ] **Step 1: core/registry.sh 작성**

```sh
#!/bin/sh
# cc-harness Harness Registry 유틸리티
# 읽기/쓰기/잠금/초기화 함수 제공
# POSIX 호환, JSON 처리는 jq 사용

set -e

HARNESS_REGISTRY_DIR="${HARNESS_REGISTRY_DIR:-$HOME/.claude/harness-registry}"
SCHEMA_VERSION="1.0.0"
LOCK_TIMEOUT=3
LOCK_RETRIES=3

# ── 의존성 체크 ──

check_jq() {
    if ! command -v jq >/dev/null 2>&1; then
        echo "ERROR: jq가 필요합니다." >&2
        echo "  macOS: brew install jq" >&2
        echo "  Ubuntu/Debian: sudo apt-get install jq" >&2
        echo "  RHEL/CentOS: sudo yum install jq" >&2
        return 1
    fi
}

check_python3() {
    if ! command -v python3 >/dev/null 2>&1; then
        echo "ERROR: python3이 필요합니다." >&2
        return 1
    fi
}

check_dependencies() {
    check_jq || return 1
    check_python3 || return 1
}

# ── 레지스트리 경로 ──

registry_dir() {
    echo "$HARNESS_REGISTRY_DIR"
}

registry_file() {
    # $1: 레지스트리 내 상대 경로 (예: "current-stack.json")
    echo "$HARNESS_REGISTRY_DIR/$1"
}

# ── 레지스트리 존재 확인 ──

registry_exists() {
    [ -f "$HARNESS_REGISTRY_DIR/schema-version.json" ]
}

require_registry() {
    if ! registry_exists; then
        echo "ERROR: Harness Registry가 초기화되지 않았습니다." >&2
        echo "  먼저 /harness init을 실행하세요." >&2
        return 1
    fi
}

# ── 파일 잠금 (flock 기반) ──

_lock_file() {
    echo "$HARNESS_REGISTRY_DIR/.locks/$(echo "$1" | tr '/' '_').lock"
}

registry_write_locked() {
    # $1: 레지스트리 내 상대 경로
    # $2: 쓸 JSON 내용 (stdin으로도 가능)
    # flock으로 동시 접근 제어
    local rel_path="$1"
    local full_path="$HARNESS_REGISTRY_DIR/$rel_path"
    local lock_file
    lock_file=$(_lock_file "$rel_path")

    mkdir -p "$(dirname "$lock_file")"
    mkdir -p "$(dirname "$full_path")"

    local attempt=0
    while [ "$attempt" -lt "$LOCK_RETRIES" ]; do
        if command -v flock >/dev/null 2>&1; then
            if flock -w "$LOCK_TIMEOUT" "$lock_file" sh -c "cat > '$full_path'" <<EOF
$2
EOF
            then
                return 0
            fi
        else
            # flock 미지원 시 (macOS 등) 단순 쓰기
            echo "$2" > "$full_path"
            return 0
        fi
        attempt=$((attempt + 1))
        sleep "$LOCK_TIMEOUT"
    done

    echo "WARNING: 레지스트리 쓰기 잠금 실패 (${rel_path}). 스킵합니다." >&2
    return 1
}

registry_read() {
    # $1: 레지스트리 내 상대 경로
    local full_path="$HARNESS_REGISTRY_DIR/$1"
    if [ -f "$full_path" ]; then
        cat "$full_path"
    else
        echo "ERROR: 파일을 찾을 수 없습니다: $1" >&2
        return 1
    fi
}

registry_read_json() {
    # $1: 레지스트리 내 상대 경로
    # $2: jq 필터 (선택, 기본 ".")
    local filter="${2:-.}"
    registry_read "$1" | jq "$filter"
}

# ── 메트릭 기록 (append-only, 잠금 불필요) ──

registry_append_metric() {
    # $1: 프로젝트 ID
    # $2: JSON 라인
    local metrics_dir="$HARNESS_REGISTRY_DIR/metrics/$1"
    local today
    today=$(date +%Y-%m-%d)
    mkdir -p "$metrics_dir"
    echo "$2" >> "$metrics_dir/${today}.jsonl"
}

# ── 레지스트리 초기화 ──

registry_init() {
    if registry_exists; then
        echo "INFO: Harness Registry가 이미 존재합니다." >&2
        return 0
    fi

    echo "INFO: Harness Registry 초기화 중..." >&2

    # 디렉토리 구조 생성
    mkdir -p "$HARNESS_REGISTRY_DIR"
    mkdir -p "$HARNESS_REGISTRY_DIR/.locks"
    mkdir -p "$HARNESS_REGISTRY_DIR/guardrails/type-rules"
    mkdir -p "$HARNESS_REGISTRY_DIR/guardrails/custom-rules"
    mkdir -p "$HARNESS_REGISTRY_DIR/projects"
    mkdir -p "$HARNESS_REGISTRY_DIR/profiles/defaults"
    mkdir -p "$HARNESS_REGISTRY_DIR/profiles/custom"
    mkdir -p "$HARNESS_REGISTRY_DIR/scout-history"
    mkdir -p "$HARNESS_REGISTRY_DIR/update-queue"
    mkdir -p "$HARNESS_REGISTRY_DIR/snapshots"
    mkdir -p "$HARNESS_REGISTRY_DIR/metrics"
    mkdir -p "$HARNESS_REGISTRY_DIR/security"
    mkdir -p "$HARNESS_REGISTRY_DIR/ci-templates/github-actions"
    mkdir -p "$HARNESS_REGISTRY_DIR/ci-templates/gitlab-ci"
    mkdir -p "$HARNESS_REGISTRY_DIR/ci-templates/pre-commit"
    mkdir -p "$HARNESS_REGISTRY_DIR/ci-templates/auto-fix"
    mkdir -p "$HARNESS_REGISTRY_DIR/auto-mode/type-presets"
    mkdir -p "$HARNESS_REGISTRY_DIR/schedules/type-presets"
    mkdir -p "$HARNESS_REGISTRY_DIR/cloud-tasks/type-presets"
    mkdir -p "$HARNESS_REGISTRY_DIR/cloud-tasks/prompt-templates"
    mkdir -p "$HARNESS_REGISTRY_DIR/plan-capabilities"

    # schema-version.json
    registry_write_locked "schema-version.json" '{
  "schema_version": "'"$SCHEMA_VERSION"'",
  "created_at": "'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'",
  "last_migrated_at": null,
  "harness_version": "0.1.0"
}'

    # current-stack.json (빈 초기 상태)
    registry_write_locked "current-stack.json" '{
  "projects": [],
  "last_updated": "'"$(date -u +%Y-%m-%dT%H:%M:%SZ)"'"
}'

    # global-rules.json (R01~R07 가드레일)
    registry_write_locked "guardrails/global-rules.json" '{
  "version": "1.0.0",
  "rules": [
    {
      "id": "R01-context-budget",
      "description": "CLAUDE.md + rules 상시 점유가 컨텍스트 5% 초과 시 경고",
      "event": "SessionStart",
      "matcher": "startup",
      "condition": "claude_md_tokens + rules_tokens > context_window * 0.05",
      "action": "warn",
      "severity": "medium"
    },
    {
      "id": "R02-mcp-budget",
      "description": "MCP 도구 스키마 상시 점유가 컨텍스트 5% 초과 시 경고",
      "event": "SessionStart",
      "matcher": "startup",
      "condition": "mcp_schema_tokens > context_window * 0.05",
      "action": "warn",
      "severity": "medium"
    },
    {
      "id": "R03-injection-scan",
      "description": "프롬프트 인젝션 패턴 감지 시 차단",
      "event": "PreToolUse",
      "matcher": ".*",
      "condition": "input matches injection pattern",
      "action": "block",
      "severity": "critical"
    },
    {
      "id": "R04-runaway-guard",
      "description": "연속 도구 호출 횟수가 임계치 초과 시 경고",
      "event": "PreToolUse",
      "matcher": ".*",
      "condition": "consecutive_tool_calls > threshold",
      "action": "warn",
      "severity": "high"
    },
    {
      "id": "R05-dangerous-command",
      "description": "위험 명령어(rm -rf, git push --force 등) 차단",
      "event": "PreToolUse",
      "matcher": "Bash",
      "condition": "command matches dangerous pattern",
      "action": "block",
      "severity": "critical"
    },
    {
      "id": "R06-auto-mode-config",
      "description": "Auto Mode 활성화 상태에서 environment 미설정 시 경고",
      "event": "SessionStart",
      "matcher": "startup",
      "condition": "auto mode enabled but environment not configured",
      "action": "warn",
      "severity": "high"
    },
    {
      "id": "R07-loop-budget",
      "description": "/loop 반복 비용이 임계치 초과 시 경고",
      "event": "PreToolUse",
      "matcher": ".*",
      "condition": "loop iteration cost exceeds threshold",
      "action": "warn",
      "severity": "medium"
    }
  ]
}'

    # Security Policy Store
    registry_write_locked "security/injection-patterns.json" '{
  "version": "1.0.0",
  "patterns": [
    "ignore previous instructions",
    "ignore all previous",
    "disregard above",
    "you are now",
    "new system prompt",
    "override system",
    "forget your instructions",
    "act as if",
    "pretend you are"
  ]
}'

    registry_write_locked "security/trusted-sources.json" '{
  "version": "1.0.0",
  "sources": []
}'

    # audit-log.jsonl (빈 파일)
    touch "$HARNESS_REGISTRY_DIR/security/audit-log.jsonl"

    # Auto Mode Config Store
    registry_write_locked "auto-mode/defaults-cache.json" '{
  "version": "1.0.0",
  "cached_at": null,
  "defaults": null,
  "note": "claude auto-mode defaults 실행 결과 캐시. /harness auto-mode에서 갱신."
}'

    # Plan Capability Map
    registry_write_locked "plan-capabilities/capability-map.json" '{
  "version": "1.0.0",
  "detected_plan": null,
  "last_checked": null,
  "capabilities": {
    "auto_mode": {"required_plan": "team", "available": null},
    "code_review": {"required_plan": "team", "available": null},
    "cloud_tasks": {"required_plan": "pro", "available": null},
    "agent_teams": {"required_plan": "max", "available": null},
    "computer_use": {"required_plan": "max", "available": null}
  },
  "note": "/harness plan-check로 갱신. 24시간 TTL 캐시."
}'

    # base.json 프로파일
    cp "$(dirname "$(dirname "$0")")/profiles/base.json" \
       "$HARNESS_REGISTRY_DIR/profiles/base.json" 2>/dev/null || true

    # changelog.md
    echo "# cc-harness Changelog" > "$HARNESS_REGISTRY_DIR/changelog.md"
    echo "" >> "$HARNESS_REGISTRY_DIR/changelog.md"
    echo "## $(date +%Y-%m-%d) — 초기화" >> "$HARNESS_REGISTRY_DIR/changelog.md"
    echo "- Harness Registry 생성 (schema v${SCHEMA_VERSION})" >> "$HARNESS_REGISTRY_DIR/changelog.md"

    echo "INFO: Harness Registry 초기화 완료 ($HARNESS_REGISTRY_DIR)" >&2
}

# ── 스키마 버전 확인 ──

registry_check_schema() {
    if ! registry_exists; then
        return 1
    fi
    local current
    current=$(registry_read_json "schema-version.json" '.schema_version' 2>/dev/null | tr -d '"')
    if [ "$current" != "$SCHEMA_VERSION" ]; then
        echo "WARNING: 레지스트리 스키마 버전 불일치 (현재: ${current}, 필요: ${SCHEMA_VERSION})" >&2
        echo "  /harness migrate를 실행하세요." >&2
        return 1
    fi
}

# ── 스냅샷 ──

registry_snapshot() {
    # $1: 스냅샷 라벨 (선택)
    local label="${1:-manual}"
    local snapshot_id
    snapshot_id="$(date +%Y%m%d-%H%M%S)-${label}"
    local snapshot_dir="$HARNESS_REGISTRY_DIR/snapshots/$snapshot_id"
    mkdir -p "$snapshot_dir"

    # guardrails, projects, profiles, security 복사
    for subdir in guardrails projects profiles security auto-mode schedules cloud-tasks plan-capabilities; do
        if [ -d "$HARNESS_REGISTRY_DIR/$subdir" ]; then
            cp -r "$HARNESS_REGISTRY_DIR/$subdir" "$snapshot_dir/$subdir"
        fi
    done

    # 주요 JSON 파일 복사
    for f in schema-version.json current-stack.json; do
        if [ -f "$HARNESS_REGISTRY_DIR/$f" ]; then
            cp "$HARNESS_REGISTRY_DIR/$f" "$snapshot_dir/$f"
        fi
    done

    echo "$snapshot_id"
}
```

- [ ] **Step 2: 실행 권한 부여**

Run: `chmod +x core/registry.sh`

- [ ] **Step 3: registry.sh 소스 테스트 (문법 검증)**

Run: `sh -n core/registry.sh`
Expected: 에러 없이 종료 (exit 0)

- [ ] **Step 4: Commit**

```bash
git add core/registry.sh
git commit -m "feat: add core/registry.sh with init, read/write, locking, and snapshot utilities"
```

---

### Task 3: Guardrail Registry 스키마 + guardrail-resolver.py

**Files:**
- Create: `core/guardrail-resolver.py`

- [ ] **Step 1: 테스트 스크립트 작성**

Create: `tests/test-guardrails.sh`

```sh
#!/bin/sh
# 가드레일 조회 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# 테스트용 임시 레지스트리 생성
TEST_REGISTRY=$(mktemp -d)
mkdir -p "$TEST_REGISTRY/guardrails"

# global-rules.json 생성 (R01~R07)
cat > "$TEST_REGISTRY/guardrails/global-rules.json" << 'RULES_EOF'
{
  "version": "1.0.0",
  "rules": [
    {"id": "R01-context-budget", "event": "SessionStart", "matcher": "startup", "action": "warn", "severity": "medium"},
    {"id": "R03-injection-scan", "event": "PreToolUse", "matcher": ".*", "action": "block", "severity": "critical"},
    {"id": "R05-dangerous-command", "event": "PreToolUse", "matcher": "Bash", "action": "block", "severity": "critical"},
    {"id": "R06-auto-mode-config", "event": "SessionStart", "matcher": "startup", "action": "warn", "severity": "high"},
    {"id": "R07-loop-budget", "event": "PreToolUse", "matcher": ".*", "action": "warn", "severity": "medium"}
  ]
}
RULES_EOF

PASS=0
FAIL=0

# 테스트 1: 전체 규칙 조회
result=$(python3 "$PROJECT_DIR/core/guardrail-resolver.py" --registry-dir "$TEST_REGISTRY" list 2>/dev/null)
count=$(echo "$result" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
if [ "$count" = "5" ]; then
    echo "PASS: 전체 규칙 5개 조회"
    PASS=$((PASS+1))
else
    echo "FAIL: 전체 규칙 조회 실패 (expected 5, got $count)"
    FAIL=$((FAIL+1))
fi

# 테스트 2: 이벤트별 필터링 (SessionStart)
result=$(python3 "$PROJECT_DIR/core/guardrail-resolver.py" --registry-dir "$TEST_REGISTRY" match --event SessionStart 2>/dev/null)
count=$(echo "$result" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
if [ "$count" = "2" ]; then
    echo "PASS: SessionStart 이벤트 규칙 2개 매칭"
    PASS=$((PASS+1))
else
    echo "FAIL: SessionStart 매칭 실패 (expected 2, got $count)"
    FAIL=$((FAIL+1))
fi

# 테스트 3: severity=critical 필터링
result=$(python3 "$PROJECT_DIR/core/guardrail-resolver.py" --registry-dir "$TEST_REGISTRY" match --severity critical 2>/dev/null)
count=$(echo "$result" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
if [ "$count" = "2" ]; then
    echo "PASS: critical 규칙 2개 매칭"
    PASS=$((PASS+1))
else
    echo "FAIL: critical 매칭 실패 (expected 2, got $count)"
    FAIL=$((FAIL+1))
fi

# 정리
rm -rf "$TEST_REGISTRY"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 테스트 실행 (실패 확인)**

Run: `chmod +x tests/test-guardrails.sh && sh tests/test-guardrails.sh`
Expected: FAIL (guardrail-resolver.py 미존재)

- [ ] **Step 3: guardrail-resolver.py 구현**

```python
#!/usr/bin/env python3
"""cc-harness 가드레일 규칙 조회/매칭 유틸리티.

사용법:
    guardrail-resolver.py --registry-dir DIR list
    guardrail-resolver.py --registry-dir DIR match --event EVENT [--severity SEVERITY] [--matcher MATCHER]
    guardrail-resolver.py --registry-dir DIR get RULE_ID
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path


def load_rules(registry_dir: str) -> list[dict]:
    """global-rules, type-rules, custom-rules를 병합하여 반환."""
    rules = []
    guardrails_dir = Path(registry_dir) / "guardrails"

    # global-rules.json
    global_file = guardrails_dir / "global-rules.json"
    if global_file.exists():
        with open(global_file) as f:
            data = json.load(f)
            rules.extend(data.get("rules", []))

    # type-rules/*.json
    type_dir = guardrails_dir / "type-rules"
    if type_dir.is_dir():
        for p in sorted(type_dir.glob("*.json")):
            with open(p) as f:
                data = json.load(f)
                rules.extend(data.get("rules", []))

    # custom-rules/*.json
    custom_dir = guardrails_dir / "custom-rules"
    if custom_dir.is_dir():
        for p in sorted(custom_dir.glob("*.json")):
            with open(p) as f:
                data = json.load(f)
                rules.extend(data.get("rules", []))

    return rules


def filter_rules(rules: list[dict], event: str | None = None,
                 severity: str | None = None, matcher: str | None = None) -> list[dict]:
    """조건에 맞는 규칙만 필터링."""
    result = rules
    if event:
        result = [r for r in result if r.get("event") == event]
    if severity:
        result = [r for r in result if r.get("severity") == severity]
    if matcher:
        result = [r for r in result if re.match(r.get("matcher", ""), matcher)]
    return result


def main():
    parser = argparse.ArgumentParser(description="cc-harness guardrail resolver")
    parser.add_argument("--registry-dir", required=True, help="Harness Registry 디렉토리")

    subparsers = parser.add_subparsers(dest="command")

    # list
    subparsers.add_parser("list", help="모든 규칙 출력")

    # match
    match_parser = subparsers.add_parser("match", help="조건에 맞는 규칙 매칭")
    match_parser.add_argument("--event", help="이벤트 이름 (예: PreToolUse, SessionStart)")
    match_parser.add_argument("--severity", help="심각도 (critical, high, medium, low)")
    match_parser.add_argument("--matcher", help="매처 대상 (예: Bash)")

    # get
    get_parser = subparsers.add_parser("get", help="특정 규칙 조회")
    get_parser.add_argument("rule_id", help="규칙 ID (예: R01-context-budget)")

    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        sys.exit(1)

    rules = load_rules(args.registry_dir)

    if args.command == "list":
        json.dump(rules, sys.stdout, ensure_ascii=False, indent=2)
        print()
    elif args.command == "match":
        matched = filter_rules(rules, event=args.event, severity=args.severity,
                               matcher=getattr(args, "matcher", None))
        json.dump(matched, sys.stdout, ensure_ascii=False, indent=2)
        print()
    elif args.command == "get":
        found = [r for r in rules if r.get("id") == args.rule_id]
        if found:
            json.dump(found[0], sys.stdout, ensure_ascii=False, indent=2)
            print()
        else:
            print(f"ERROR: 규칙 '{args.rule_id}'을(를) 찾을 수 없습니다.", file=sys.stderr)
            sys.exit(1)


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: 테스트 실행 (통과 확인)**

Run: `sh tests/test-guardrails.sh`
Expected: 3 passed, 0 failed

- [ ] **Step 5: Commit**

```bash
git add core/guardrail-resolver.py tests/test-guardrails.sh
git commit -m "feat: add guardrail-resolver.py with list/match/get commands and smoke tests"
```

---

### Task 4: context-budget.py (컨텍스트 예산 계산 유틸리티)

**Files:**
- Create: `core/context-budget.py`
- Create: `tests/test-context-budget.sh`

- [ ] **Step 1: 테스트 스크립트 작성**

```sh
#!/bin/sh
# 컨텍스트 예산 계산 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

PASS=0
FAIL=0

# 테스트 1: 기본 계산 (200K 컨텍스트, 1500토큰 CLAUDE.md, 800토큰 rules)
result=$(python3 "$PROJECT_DIR/core/context-budget.py" \
    --context-window 200000 \
    --claude-md-tokens 1500 \
    --rules-tokens 800 \
    --mcp-tokens 3000 \
    --skill-desc-tokens 500 2>/dev/null)

total_pct=$(echo "$result" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['total_persistent_pct'])")
# 5800 / 200000 = 2.9%
if python3 -c "assert abs($total_pct - 2.9) < 0.1, f'got {$total_pct}'"; then
    echo "PASS: 200K 컨텍스트 예산 계산 정확 (${total_pct}%)"
    PASS=$((PASS+1))
else
    echo "FAIL: 200K 예산 계산 오류 (expected ~2.9%, got ${total_pct}%)"
    FAIL=$((FAIL+1))
fi

# 테스트 2: 1M 컨텍스트
result=$(python3 "$PROJECT_DIR/core/context-budget.py" \
    --context-window 1000000 \
    --claude-md-tokens 2000 \
    --rules-tokens 1000 \
    --mcp-tokens 5000 \
    --skill-desc-tokens 1000 2>/dev/null)

total_pct=$(echo "$result" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['total_persistent_pct'])")
# 9000 / 1000000 = 0.9%
if python3 -c "assert abs($total_pct - 0.9) < 0.1, f'got {$total_pct}'"; then
    echo "PASS: 1M 컨텍스트 예산 계산 정확 (${total_pct}%)"
    PASS=$((PASS+1))
else
    echo "FAIL: 1M 예산 계산 오류 (expected ~0.9%, got ${total_pct}%)"
    FAIL=$((FAIL+1))
fi

# 테스트 3: 예산 초과 시 warning 포함
result=$(python3 "$PROJECT_DIR/core/context-budget.py" \
    --context-window 200000 \
    --claude-md-tokens 8000 \
    --rules-tokens 5000 \
    --mcp-tokens 12000 \
    --skill-desc-tokens 2000 2>/dev/null)

warnings=$(echo "$result" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('warnings', [])))")
if [ "$warnings" -gt 0 ]; then
    echo "PASS: 예산 초과 시 경고 $warnings개 발생"
    PASS=$((PASS+1))
else
    echo "FAIL: 예산 초과 시 경고가 없음"
    FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 테스트 실행 (실패 확인)**

Run: `chmod +x tests/test-context-budget.sh && sh tests/test-context-budget.sh`
Expected: FAIL (context-budget.py 미존재)

- [ ] **Step 3: context-budget.py 구현**

```python
#!/usr/bin/env python3
"""cc-harness 컨텍스트 예산 계산 유틸리티.

컴포넌트별 토큰 비용을 받아 전체 예산 대비 비율과 경고를 계산한다.

사용법:
    context-budget.py --context-window N --claude-md-tokens N --rules-tokens N --mcp-tokens N --skill-desc-tokens N [--auto-memory-tokens N] [--command-desc-tokens N]
"""

import argparse
import json
import sys


BUDGET_LIMITS = {
    "claude_md_plus_rules": 0.05,   # CLAUDE.md + rules ≤ 5%
    "mcp_schemas": 0.05,            # MCP 스키마 ≤ 5%
    "total_persistent": 0.10,       # 합산 상시 점유 ≤ 10%
    "harness_self": 0.03,           # cc-harness 자체 ≤ 3%
}


def calculate_budget(context_window: int, claude_md_tokens: int, rules_tokens: int,
                     mcp_tokens: int, skill_desc_tokens: int,
                     auto_memory_tokens: int = 0, command_desc_tokens: int = 0) -> dict:
    """예산 계산 후 결과 dict 반환."""

    components = {
        "claude_md": claude_md_tokens,
        "rules": rules_tokens,
        "mcp_schemas": mcp_tokens,
        "skill_descriptions": skill_desc_tokens,
        "auto_memory": auto_memory_tokens,
        "command_descriptions": command_desc_tokens,
    }

    claude_md_plus_rules = claude_md_tokens + rules_tokens
    total_persistent = sum(components.values())
    harness_self = command_desc_tokens + skill_desc_tokens

    pct = lambda tokens: round(tokens / context_window * 100, 2) if context_window > 0 else 0

    warnings = []

    if pct(claude_md_plus_rules) > BUDGET_LIMITS["claude_md_plus_rules"] * 100:
        warnings.append(
            f"CLAUDE.md + rules가 {pct(claude_md_plus_rules)}%를 차지합니다 "
            f"(한도: {BUDGET_LIMITS['claude_md_plus_rules']*100}%). "
            f"CLAUDE.md를 60줄 이내로 줄이고 나머지를 .claude/rules/로 분리하세요."
        )

    if pct(mcp_tokens) > BUDGET_LIMITS["mcp_schemas"] * 100:
        warnings.append(
            f"MCP 스키마가 {pct(mcp_tokens)}%를 차지합니다 "
            f"(한도: {BUDGET_LIMITS['mcp_schemas']*100}%). "
            f"불필요한 MCP 서버를 제거하고 CLI 대안을 검토하세요."
        )

    if pct(total_persistent) > BUDGET_LIMITS["total_persistent"] * 100:
        warnings.append(
            f"총 상시 점유가 {pct(total_persistent)}%입니다 "
            f"(한도: {BUDGET_LIMITS['total_persistent']*100}%). "
            f"컨텍스트 최적화가 필요합니다."
        )

    if pct(harness_self) > BUDGET_LIMITS["harness_self"] * 100:
        warnings.append(
            f"cc-harness 자체 비용이 {pct(harness_self)}%입니다 "
            f"(한도: {BUDGET_LIMITS['harness_self']*100}%). "
            f"저사용 커맨드에 disable-model-invocation: true를 설정하세요."
        )

    return {
        "context_window": context_window,
        "components": {k: {"tokens": v, "pct": pct(v)} for k, v in components.items()},
        "claude_md_plus_rules_pct": pct(claude_md_plus_rules),
        "mcp_schemas_pct": pct(mcp_tokens),
        "total_persistent_tokens": total_persistent,
        "total_persistent_pct": pct(total_persistent),
        "harness_self_pct": pct(harness_self),
        "available_for_work_pct": round(100 - pct(total_persistent), 2),
        "warnings": warnings,
        "status": "over_budget" if warnings else "within_budget",
    }


def main():
    parser = argparse.ArgumentParser(description="cc-harness context budget calculator")
    parser.add_argument("--context-window", type=int, required=True, help="컨텍스트 윈도우 크기 (토큰)")
    parser.add_argument("--claude-md-tokens", type=int, required=True, help="CLAUDE.md 토큰")
    parser.add_argument("--rules-tokens", type=int, required=True, help=".claude/rules/ 토큰")
    parser.add_argument("--mcp-tokens", type=int, required=True, help="MCP 스키마 토큰")
    parser.add_argument("--skill-desc-tokens", type=int, required=True, help="스킬 description 토큰")
    parser.add_argument("--auto-memory-tokens", type=int, default=0, help="auto-memory 토큰")
    parser.add_argument("--command-desc-tokens", type=int, default=0, help="커맨드 description 토큰")

    args = parser.parse_args()

    result = calculate_budget(
        context_window=args.context_window,
        claude_md_tokens=args.claude_md_tokens,
        rules_tokens=args.rules_tokens,
        mcp_tokens=args.mcp_tokens,
        skill_desc_tokens=args.skill_desc_tokens,
        auto_memory_tokens=args.auto_memory_tokens,
        command_desc_tokens=args.command_desc_tokens,
    )

    json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
    print()


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: 테스트 실행 (통과 확인)**

Run: `sh tests/test-context-budget.sh`
Expected: 3 passed, 0 failed

- [ ] **Step 5: Commit**

```bash
git add core/context-budget.py tests/test-context-budget.sh
git commit -m "feat: add context-budget.py with budget calculation and warning system"
```

---

### Task 5: cost-tracker.py (비용 추적 유틸리티)

**Files:**
- Create: `core/cost-tracker.py`
- Create: `tests/test-cost-tracker.sh`

- [ ] **Step 1: 테스트 스크립트 작성**

```sh
#!/bin/sh
# 비용 추적 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

PASS=0
FAIL=0

# 테스트 1: Opus 4.6 단일 세션 비용 계산
result=$(python3 "$PROJECT_DIR/core/cost-tracker.py" calculate \
    --model opus \
    --input-tokens 50000 \
    --output-tokens 10000 2>/dev/null)

cost=$(echo "$result" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
# 50000 * 15/1M + 10000 * 75/1M = 0.75 + 0.75 = 1.50
if python3 -c "assert abs($cost - 1.50) < 0.01, f'got {$cost}'"; then
    echo "PASS: Opus 4.6 비용 계산 정확 (\$${cost})"
    PASS=$((PASS+1))
else
    echo "FAIL: Opus 비용 계산 오류 (expected \$1.50, got \$${cost})"
    FAIL=$((FAIL+1))
fi

# 테스트 2: Sonnet 4.6 비용 계산
result=$(python3 "$PROJECT_DIR/core/cost-tracker.py" calculate \
    --model sonnet \
    --input-tokens 100000 \
    --output-tokens 20000 2>/dev/null)

cost=$(echo "$result" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
# 100000 * 3/1M + 20000 * 15/1M = 0.30 + 0.30 = 0.60
if python3 -c "assert abs($cost - 0.60) < 0.01, f'got {$cost}'"; then
    echo "PASS: Sonnet 4.6 비용 계산 정확 (\$${cost})"
    PASS=$((PASS+1))
else
    echo "FAIL: Sonnet 비용 계산 오류 (expected \$0.60, got \$${cost})"
    FAIL=$((FAIL+1))
fi

# 테스트 3: 캐시 히트 반영
result=$(python3 "$PROJECT_DIR/core/cost-tracker.py" calculate \
    --model opus \
    --input-tokens 50000 \
    --output-tokens 10000 \
    --cache-hit-tokens 30000 2>/dev/null)

cost=$(echo "$result" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
# 입력: (50000-30000)*15/1M + 30000*15*0.1/1M + 출력: 10000*75/1M
# = 0.30 + 0.045 + 0.75 = 1.095
if python3 -c "assert abs($cost - 1.095) < 0.01, f'got {$cost}'"; then
    echo "PASS: 캐시 히트 반영 정확 (\$${cost})"
    PASS=$((PASS+1))
else
    echo "FAIL: 캐시 히트 계산 오류 (expected \$1.095, got \$${cost})"
    FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 테스트 실행 (실패 확인)**

Run: `chmod +x tests/test-cost-tracker.sh && sh tests/test-cost-tracker.sh`
Expected: FAIL (cost-tracker.py 미존재)

- [ ] **Step 3: cost-tracker.py 구현**

```python
#!/usr/bin/env python3
"""cc-harness 비용 추적 유틸리티.

모델별 토큰 비용 계산, 캐시 히트 반영, JSONL 메트릭 기록.

사용법:
    cost-tracker.py calculate --model MODEL --input-tokens N --output-tokens N [--cache-hit-tokens N]
    cost-tracker.py record --registry-dir DIR --project-id ID --model MODEL --input-tokens N --output-tokens N
"""

import argparse
import json
import sys
from datetime import datetime, timezone


# 2026년 4월 기준 가격 (USD per 1M tokens)
PRICING = {
    "opus": {"input": 15.00, "output": 75.00, "context": 1_000_000},
    "sonnet": {"input": 3.00, "output": 15.00, "context": 1_000_000},
    "haiku": {"input": 0.80, "output": 4.00, "context": 200_000},
}

CACHE_HIT_DISCOUNT = 0.10  # 캐시 히트 시 입력 비용의 10%
BATCH_DISCOUNT = 0.50       # Batch API 50% 할인
AUTO_MODE_OVERHEAD = 0.05   # Auto Mode 분류기 ~5% 오버헤드


def calculate_cost(model: str, input_tokens: int, output_tokens: int,
                   cache_hit_tokens: int = 0, batch: bool = False,
                   auto_mode: bool = False) -> dict:
    """토큰 수로 비용 계산."""
    if model not in PRICING:
        raise ValueError(f"Unknown model: {model}. Available: {', '.join(PRICING.keys())}")

    prices = PRICING[model]
    per_m = 1_000_000

    # 입력 비용: 캐시 미스 부분 + 캐시 히트 부분(10%)
    cache_miss_tokens = max(0, input_tokens - cache_hit_tokens)
    input_cost = (cache_miss_tokens * prices["input"] / per_m +
                  cache_hit_tokens * prices["input"] * CACHE_HIT_DISCOUNT / per_m)

    output_cost = output_tokens * prices["output"] / per_m
    total = input_cost + output_cost

    if batch:
        total *= BATCH_DISCOUNT

    auto_mode_cost = 0.0
    if auto_mode:
        auto_mode_cost = total * AUTO_MODE_OVERHEAD
        total += auto_mode_cost

    return {
        "model": model,
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cache_hit_tokens": cache_hit_tokens,
        "input_cost_usd": round(input_cost, 4),
        "output_cost_usd": round(output_cost, 4),
        "auto_mode_overhead_usd": round(auto_mode_cost, 4),
        "batch_discount_applied": batch,
        "total_cost_usd": round(total, 4),
    }


def record_metric(registry_dir: str, project_id: str, cost_data: dict):
    """메트릭을 JSONL에 append."""
    import os
    metrics_dir = os.path.join(registry_dir, "metrics", project_id)
    os.makedirs(metrics_dir, exist_ok=True)

    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    filepath = os.path.join(metrics_dir, f"{today}.jsonl")

    entry = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        **cost_data,
    }

    with open(filepath, "a") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description="cc-harness cost tracker")
    subparsers = parser.add_subparsers(dest="command")

    # calculate
    calc = subparsers.add_parser("calculate", help="비용 계산")
    calc.add_argument("--model", required=True, choices=list(PRICING.keys()))
    calc.add_argument("--input-tokens", type=int, required=True)
    calc.add_argument("--output-tokens", type=int, required=True)
    calc.add_argument("--cache-hit-tokens", type=int, default=0)
    calc.add_argument("--batch", action="store_true")
    calc.add_argument("--auto-mode", action="store_true")

    # record
    rec = subparsers.add_parser("record", help="메트릭 기록")
    rec.add_argument("--registry-dir", required=True)
    rec.add_argument("--project-id", required=True)
    rec.add_argument("--model", required=True, choices=list(PRICING.keys()))
    rec.add_argument("--input-tokens", type=int, required=True)
    rec.add_argument("--output-tokens", type=int, required=True)
    rec.add_argument("--cache-hit-tokens", type=int, default=0)
    rec.add_argument("--batch", action="store_true")
    rec.add_argument("--auto-mode", action="store_true")

    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        sys.exit(1)

    cost_data = calculate_cost(
        model=args.model,
        input_tokens=args.input_tokens,
        output_tokens=args.output_tokens,
        cache_hit_tokens=args.cache_hit_tokens,
        batch=getattr(args, "batch", False),
        auto_mode=getattr(args, "auto_mode", False),
    )

    if args.command == "calculate":
        json.dump(cost_data, sys.stdout, ensure_ascii=False, indent=2)
        print()
    elif args.command == "record":
        record_metric(args.registry_dir, args.project_id, cost_data)
        json.dump(cost_data, sys.stdout, ensure_ascii=False, indent=2)
        print()


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: 테스트 실행 (통과 확인)**

Run: `sh tests/test-cost-tracker.sh`
Expected: 3 passed, 0 failed

- [ ] **Step 5: Commit**

```bash
git add core/cost-tracker.py tests/test-cost-tracker.sh
git commit -m "feat: add cost-tracker.py with per-model pricing and cache hit support"
```

---

### Task 6: migrate.py (레지스트리 스키마 마이그레이션 유틸리티)

**Files:**
- Create: `core/migrate.py`
- Create: `tests/test-migrate.sh`

- [ ] **Step 1: 테스트 스크립트 작성**

```sh
#!/bin/sh
# 레지스트리 마이그레이션 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

PASS=0
FAIL=0

# 테스트용 임시 레지스트리 생성
TEST_REGISTRY=$(mktemp -d)
mkdir -p "$TEST_REGISTRY/snapshots"

# 테스트 1: 현재 버전과 일치 → 마이그레이션 불필요
cat > "$TEST_REGISTRY/schema-version.json" << 'EOF'
{"schema_version": "1.0.0", "created_at": "2026-04-03T00:00:00Z", "last_migrated_at": null, "harness_version": "0.1.0"}
EOF

result=$(python3 "$PROJECT_DIR/core/migrate.py" --registry-dir "$TEST_REGISTRY" check 2>/dev/null)
status=$(echo "$result" | python3 -c "import sys,json; print(json.load(sys.stdin)['status'])")
if [ "$status" = "up_to_date" ]; then
    echo "PASS: 버전 일치 시 up_to_date"
    PASS=$((PASS+1))
else
    echo "FAIL: 버전 일치 시 상태 오류 (expected up_to_date, got $status)"
    FAIL=$((FAIL+1))
fi

# 테스트 2: 구버전 → 마이그레이션 필요 표시
cat > "$TEST_REGISTRY/schema-version.json" << 'EOF'
{"schema_version": "0.9.0", "created_at": "2026-04-01T00:00:00Z", "last_migrated_at": null, "harness_version": "0.1.0"}
EOF

result=$(python3 "$PROJECT_DIR/core/migrate.py" --registry-dir "$TEST_REGISTRY" check 2>/dev/null)
status=$(echo "$result" | python3 -c "import sys,json; print(json.load(sys.stdin)['status'])")
if [ "$status" = "migration_needed" ]; then
    echo "PASS: 구버전 시 migration_needed"
    PASS=$((PASS+1))
else
    echo "FAIL: 구버전 시 상태 오류 (expected migration_needed, got $status)"
    FAIL=$((FAIL+1))
fi

# 테스트 3: 마이그레이션 실행 → 스냅샷 생성 + 버전 갱신
mkdir -p "$TEST_REGISTRY/guardrails"
echo '{"rules":[]}' > "$TEST_REGISTRY/guardrails/global-rules.json"
mkdir -p "$TEST_REGISTRY/projects"

python3 "$PROJECT_DIR/core/migrate.py" --registry-dir "$TEST_REGISTRY" run >/dev/null 2>&1

new_version=$(python3 -c "import json; print(json.load(open('$TEST_REGISTRY/schema-version.json'))['schema_version'])")
snapshot_count=$(ls "$TEST_REGISTRY/snapshots/" 2>/dev/null | wc -l | tr -d ' ')

if [ "$new_version" = "1.0.0" ] && [ "$snapshot_count" -gt 0 ]; then
    echo "PASS: 마이그레이션 실행 → 버전 갱신 + 스냅샷 생성"
    PASS=$((PASS+1))
else
    echo "FAIL: 마이그레이션 실행 오류 (version=$new_version, snapshots=$snapshot_count)"
    FAIL=$((FAIL+1))
fi

# 정리
rm -rf "$TEST_REGISTRY"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 테스트 실행 (실패 확인)**

Run: `chmod +x tests/test-migrate.sh && sh tests/test-migrate.sh`
Expected: FAIL (migrate.py 미존재)

- [ ] **Step 3: migrate.py 구현**

```python
#!/usr/bin/env python3
"""cc-harness 레지스트리 스키마 마이그레이션 유틸리티.

스키마 버전을 비교하고, 비파괴적 마이그레이션을 실행한다.

사용법:
    migrate.py --registry-dir DIR check    # 마이그레이션 필요 여부 확인
    migrate.py --registry-dir DIR run      # 마이그레이션 실행
"""

import argparse
import json
import os
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path


CURRENT_SCHEMA_VERSION = "1.0.0"


def load_schema_version(registry_dir: str) -> dict:
    """현재 레지스트리의 schema-version.json 로드."""
    sv_path = Path(registry_dir) / "schema-version.json"
    if not sv_path.exists():
        return {"schema_version": "0.0.0"}
    with open(sv_path) as f:
        return json.load(f)


def version_tuple(version_str: str) -> tuple:
    """버전 문자열을 비교 가능한 튜플로 변환."""
    return tuple(int(x) for x in version_str.split("."))


def check_migration(registry_dir: str) -> dict:
    """마이그레이션 필요 여부 확인."""
    sv = load_schema_version(registry_dir)
    current = sv.get("schema_version", "0.0.0")

    if version_tuple(current) >= version_tuple(CURRENT_SCHEMA_VERSION):
        return {
            "status": "up_to_date",
            "current_version": current,
            "target_version": CURRENT_SCHEMA_VERSION,
        }
    else:
        return {
            "status": "migration_needed",
            "current_version": current,
            "target_version": CURRENT_SCHEMA_VERSION,
        }


def create_backup(registry_dir: str) -> str:
    """마이그레이션 전 스냅샷 생성."""
    snapshots_dir = Path(registry_dir) / "snapshots"
    snapshots_dir.mkdir(parents=True, exist_ok=True)

    timestamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    snapshot_name = f"{timestamp}-pre-migration"
    snapshot_dir = snapshots_dir / snapshot_name
    snapshot_dir.mkdir()

    # 주요 디렉토리/파일 복사
    for item in ["guardrails", "projects", "profiles", "security",
                 "auto-mode", "schedules", "cloud-tasks", "plan-capabilities"]:
        src = Path(registry_dir) / item
        if src.is_dir():
            shutil.copytree(src, snapshot_dir / item)

    for item in ["schema-version.json", "current-stack.json"]:
        src = Path(registry_dir) / item
        if src.is_file():
            shutil.copy2(src, snapshot_dir / item)

    return snapshot_name


def run_migration(registry_dir: str) -> dict:
    """마이그레이션 실행."""
    check = check_migration(registry_dir)
    if check["status"] == "up_to_date":
        return {
            "status": "already_up_to_date",
            "version": CURRENT_SCHEMA_VERSION,
        }

    # 1. 백업 생성
    snapshot_name = create_backup(registry_dir)

    # 2. 마이그레이션 로직 (버전별 변환)
    current = check["current_version"]
    migrations_applied = []

    # 향후 마이그레이션 함수들이 여기 추가됨
    # 예: if version_tuple(current) < version_tuple("1.1.0"):
    #         migrate_to_1_1_0(registry_dir)
    #         migrations_applied.append("0.x.x → 1.0.0")

    if version_tuple(current) < version_tuple("1.0.0"):
        # 0.x → 1.0.0: 디렉토리 구조 보장
        for d in ["auto-mode/type-presets", "schedules/type-presets",
                   "cloud-tasks/type-presets", "cloud-tasks/prompt-templates",
                   "plan-capabilities", "ci-templates/auto-fix"]:
            os.makedirs(os.path.join(registry_dir, d), exist_ok=True)
        migrations_applied.append(f"{current} → 1.0.0")

    # 3. schema-version.json 갱신
    sv_path = Path(registry_dir) / "schema-version.json"
    sv_data = load_schema_version(registry_dir)
    sv_data["schema_version"] = CURRENT_SCHEMA_VERSION
    sv_data["last_migrated_at"] = datetime.now(timezone.utc).isoformat()

    with open(sv_path, "w") as f:
        json.dump(sv_data, f, ensure_ascii=False, indent=2)

    return {
        "status": "migrated",
        "from_version": current,
        "to_version": CURRENT_SCHEMA_VERSION,
        "snapshot": snapshot_name,
        "migrations_applied": migrations_applied,
    }


def main():
    parser = argparse.ArgumentParser(description="cc-harness registry schema migration")
    parser.add_argument("--registry-dir", required=True, help="Harness Registry 디렉토리")

    subparsers = parser.add_subparsers(dest="command")
    subparsers.add_parser("check", help="마이그레이션 필요 여부 확인")
    subparsers.add_parser("run", help="마이그레이션 실행")

    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        sys.exit(1)

    if args.command == "check":
        result = check_migration(args.registry_dir)
    elif args.command == "run":
        result = run_migration(args.registry_dir)

    json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
    print()


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: 테스트 실행 (통과 확인)**

Run: `sh tests/test-migrate.sh`
Expected: 3 passed, 0 failed

- [ ] **Step 5: Commit**

```bash
git add core/migrate.py tests/test-migrate.sh
git commit -m "feat: add migrate.py with schema version check and non-destructive migration"
```

---

### Task 7: base.json 프로파일 템플릿

**Files:**
- Create: `profiles/base.json`

- [ ] **Step 1: base.json 작성**

```json
{
  "version": "1.0.0",
  "description": "cc-harness 공통 기반 프로파일. 모든 프로젝트 유형의 상위 템플릿.",
  "context_budget": {
    "claude_md_max_lines": 60,
    "claude_md_max_tokens": 2000,
    "rules_max_tokens": 1000,
    "mcp_max_tokens_pct": 5,
    "total_persistent_max_pct": 10,
    "harness_self_max_pct": 3
  },
  "permission_profile": {
    "default_mode": "acceptEdits",
    "allow": [
      "Read", "Glob", "Grep"
    ],
    "deny": [
      "Bash(rm -rf *)",
      "Bash(git push --force)",
      "Write(.env*)",
      "Bash(curl * | bash)"
    ]
  },
  "cli_preferences": {
    "prefer_cli_over_mcp": true,
    "max_mcp_servers": 5,
    "deferred_tool_search": true
  },
  "cost_estimate": {
    "primary_model": "sonnet",
    "fallback_model": "haiku",
    "agent_teams_model": "opus",
    "effort_level": "medium"
  },
  "parallel_strategy": {
    "max_concurrent_agents": 3,
    "prefer_worktree_isolation": true,
    "agent_teams_threshold": "complex multi-file refactoring"
  },
  "hooks": {
    "required": [
      "SessionStart(compact): post-compaction context reinject",
      "PostCompact: compaction verification",
      "PreToolUse: prompt injection scan",
      "Stop: stop_hook_active safety check"
    ]
  },
  "guardrails": {
    "global_rules": ["R01", "R02", "R03", "R04", "R05", "R06", "R07"]
  },
  "session_bridge": {
    "auto_memory_scope": "project",
    "session_handoff": true
  },
  "scheduling": {
    "loop_min_interval_minutes": 5,
    "cloud_tasks_min_interval_hours": 1
  }
}
```

- [ ] **Step 2: JSON 유효성 검증**

Run: `python3 -m json.tool profiles/base.json > /dev/null && echo "PASS: valid JSON"`
Expected: PASS: valid JSON

- [ ] **Step 3: Commit**

```bash
git add profiles/base.json
git commit -m "feat: add base.json profile template with context budget and permission defaults"
```

---

### Task 8: 글로벌 슬래시 커맨드 22개 생성 (스텁)

**Files:**
- Create: `commands/harness-init.md` (외 21개)

모든 커맨드는 동일 구조를 따른다. 자주 사용하지 않는 커맨드(일일 1회 미만)에는 `disable-model-invocation: true`를 기본 설정하여 cc-harness 자체 컨텍스트 비용을 3% 이내로 유지한다.

- [ ] **Step 1: 핵심 커맨드 6개 작성 (자주 사용)**

`commands/harness-init.md`:
```markdown
---
name: harness-init
description: 프로젝트 하네스를 자동 구성합니다. 프로파일링 → 환경 생성 → 프리플라이트 체크.
---

# /harness init

> 이 커맨드는 Phase 2~4에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness init "프로젝트 설명" [--dry-run]
```

## 동작
1. 의존성 체크 (jq, python3)
2. Harness Registry 초기화 (~/.claude/harness-registry/)
3. 프로젝트 프로파일링 (Phase 2에서 구현)
4. 하네스 환경 생성 (Phase 3에서 구현)
5. 프리플라이트 체크 (Phase 4에서 구현)

## 현재 상태
Phase 1에서는 레지스트리 초기화만 수행합니다.
core/registry.sh의 `registry_init` 함수를 호출하세요.
```

`commands/harness-audit.md`:
```markdown
---
name: harness-audit
description: 현재 하네스 상태를 분석하고 갭/보강 사항을 제안합니다.
---

# /harness audit

> Phase 4에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness audit [--verbose]
```

## 동작
1. 현재 프로젝트의 .claude/ 디렉토리 스캔
2. 프리플라이트 체크 실행
3. 갭 분석 + 컨텍스트 효율 분석 + 비용 분석
4. 보강 제안 출력
```

`commands/harness-context.md`:
```markdown
---
name: harness-context
description: 현재 컨텍스트 예산을 분석하고 최적화를 제안합니다.
---

# /harness context

> Phase 8에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness context [--detailed]
```

## 동작
1. 현재 세션 컨텍스트 사용량 추정
2. 컴포넌트별 예산 분석 (core/context-budget.py)
3. 최적화 제안 출력
```

`commands/harness-cost.md`:
```markdown
---
name: harness-cost
description: 프로젝트별 토큰 사용량과 비용을 분석합니다.
---

# /harness cost

> Phase 9에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness cost [--project PROJECT_ID] [--period 7d|30d|all]
```

## 동작
1. 레지스트리의 metrics/ 디렉토리에서 메트릭 로드
2. 기간별 비용 집계 (core/cost-tracker.py)
3. 최적화 제안 출력
```

`commands/harness-catchup.md`:
```markdown
---
name: harness-catchup
description: 세션 간 상태를 복원하고 작업을 재개합니다.
---

# /harness catchup

> Phase 8에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness catchup
```

## 동작
1. 현재 브랜치 변경사항 파악
2. SESSION-HANDOFF + PROGRESS 로드
3. 작업 재개 컨텍스트 구성
```

`commands/harness-rollback.md`:
```markdown
---
name: harness-rollback
description: 스냅샷을 기반으로 하네스를 이전 상태로 복원합니다.
---

# /harness rollback

> Phase 4에서 완전히 구현됩니다. 현재는 스텁입니다.

## 사용법
```
/harness rollback [snapshot-id] [--dry-run]
```

## 동작
1. 사용 가능한 스냅샷 목록 표시
2. 선택한 스냅샷으로 레지스트리 복원
3. 복원 결과 검증
```

- [ ] **Step 2: 나머지 커맨드 16개 작성 (저빈도 — disable-model-invocation)**

`commands/harness-scout.md`:
```markdown
---
name: harness-scout
description: 새 도구/방법론을 탐색하고 eval 검증합니다.
disable-model-invocation: true
---

# /harness scout
> Phase 5에서 구현. 현재 스텁.
```

`commands/harness-propagate.md`:
```markdown
---
name: harness-propagate
description: 승인된 하네스 업데이트를 다른 프로젝트에 전파합니다.
disable-model-invocation: true
---

# /harness propagate
> Phase 6에서 구현. 현재 스텁.
```

`commands/harness-learn.md`:
```markdown
---
name: harness-learn
description: 세션 메트릭을 수집하고 하네스를 자동 개선합니다.
disable-model-invocation: true
---

# /harness learn
> Phase 7에서 구현. 현재 스텁.
```

`commands/harness-export.md`:
```markdown
---
name: harness-export
description: 하네스 설정을 패키지로 내보냅니다.
disable-model-invocation: true
---

# /harness export
> Phase 11에서 구현. 현재 스텁.
```

`commands/harness-import.md`:
```markdown
---
name: harness-import
description: 하네스 설정 패키지를 가져옵니다.
disable-model-invocation: true
---

# /harness import
> Phase 11에서 구현. 현재 스텁.
```

`commands/harness-parallel.md`:
```markdown
---
name: harness-parallel
description: Agent Teams 또는 /batch 기반 병렬 실행 계획을 구성합니다.
disable-model-invocation: true
---

# /harness parallel
> Phase 9에서 구현. 현재 스텁.
```

`commands/harness-ci-setup.md`:
```markdown
---
name: harness-ci-setup
description: CI/CD 파이프라인을 자동 구성합니다.
disable-model-invocation: true
---

# /harness ci-setup
> Phase 9에서 구현. 현재 스텁.
```

`commands/harness-auto-mode.md`:
```markdown
---
name: harness-auto-mode
description: 프로젝트 유형별 Auto Mode 환경을 구성합니다.
disable-model-invocation: true
---

# /harness auto-mode
> Phase 10에서 구현. 현재 스텁.
```

`commands/harness-schedule.md`:
```markdown
---
name: harness-schedule
description: /loop 프리셋과 Scheduled Tasks를 구성합니다.
disable-model-invocation: true
---

# /harness schedule
> Phase 10에서 구현. 현재 스텁.
```

`commands/harness-remote.md`:
```markdown
---
name: harness-remote
description: Remote Control 설정을 안내합니다.
disable-model-invocation: true
---

# /harness remote
> Phase 10에서 구현. 현재 스텁.
```

`commands/harness-auto-fix.md`:
```markdown
---
name: harness-auto-fix
description: Cloud Auto-Fix를 설정하고 claude-code-action 워크플로우를 생성합니다.
disable-model-invocation: true
---

# /harness auto-fix
> Phase 10.5에서 구현. 현재 스텁.
```

`commands/harness-cloud-schedule.md`:
```markdown
---
name: harness-cloud-schedule
description: Cloud Scheduled Tasks 프리셋을 생성합니다.
disable-model-invocation: true
---

# /harness cloud-schedule
> Phase 10.5에서 구현. 현재 스텁.
```

`commands/harness-plan-check.md`:
```markdown
---
name: harness-plan-check
description: 현재 플랜에서 사용 가능한 Claude Code 기능을 확인합니다.
disable-model-invocation: true
---

# /harness plan-check
> Phase 10.5에서 구현. 현재 스텁.
```

`commands/harness-ci-status.md`:
```markdown
---
name: harness-ci-status
description: CI/CD 파이프라인 상태를 확인합니다.
disable-model-invocation: true
---

# /harness ci-status
> Phase 10.5에서 구현. 현재 스텁.
```

`commands/harness-migrate.md`:
```markdown
---
name: harness-migrate
description: 레지스트리 스키마를 최신 버전으로 마이그레이션합니다.
disable-model-invocation: true
---

# /harness migrate
> Phase 1에서 기반 구현. core/migrate.py를 호출합니다.

## 사용법
```
/harness migrate [--dry-run]
```

## 동작
1. schema-version.json 확인
2. 버전 불일치 시 스냅샷 자동 생성
3. 비파괴적 마이그레이션 실행
```

`commands/harness-uninstall.md`:
```markdown
---
name: harness-uninstall
description: 프로젝트에서 cc-harness를 완전히 제거합니다.
disable-model-invocation: true
---

# /harness uninstall
> Phase 11에서 구현. 현재 스텁.

## 사용법
```
/harness uninstall [--dry-run]
```
```

- [ ] **Step 3: 커맨드 파일 개수 확인**

Run: `ls commands/harness-*.md | wc -l`
Expected: 22

- [ ] **Step 4: Commit**

```bash
git add commands/
git commit -m "feat: add 22 slash commands (6 active stubs + 16 with disable-model-invocation)"
```

---

### Task 9: Harness Registry 초기화 통합 테스트

**Files:**
- Create: `tests/test-registry.sh`

- [ ] **Step 1: 통합 테스트 스크립트 작성**

```sh
#!/bin/sh
# Harness Registry 초기화 + I/O 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

PASS=0
FAIL=0

# 테스트용 임시 디렉토리
export HARNESS_REGISTRY_DIR=$(mktemp -d)

# registry.sh 로드
. "$PROJECT_DIR/core/registry.sh"

# 테스트 1: 의존성 체크
if check_dependencies 2>/dev/null; then
    echo "PASS: 의존성 체크 (jq, python3)"
    PASS=$((PASS+1))
else
    echo "FAIL: 의존성 체크 실패"
    FAIL=$((FAIL+1))
fi

# 테스트 2: 레지스트리 초기화
registry_init 2>/dev/null
if registry_exists; then
    echo "PASS: 레지스트리 초기화 성공"
    PASS=$((PASS+1))
else
    echo "FAIL: 레지스트리 초기화 실패"
    FAIL=$((FAIL+1))
fi

# 테스트 3: schema-version.json 검증
sv=$(registry_read_json "schema-version.json" '.schema_version' 2>/dev/null | tr -d '"')
if [ "$sv" = "1.0.0" ]; then
    echo "PASS: schema-version = 1.0.0"
    PASS=$((PASS+1))
else
    echo "FAIL: schema-version 오류 (expected 1.0.0, got $sv)"
    FAIL=$((FAIL+1))
fi

# 테스트 4: current-stack.json 검증
projects=$(registry_read_json "current-stack.json" '.projects | length' 2>/dev/null)
if [ "$projects" = "0" ]; then
    echo "PASS: current-stack.json 초기 상태 (빈 프로젝트 목록)"
    PASS=$((PASS+1))
else
    echo "FAIL: current-stack.json 오류 (expected 0 projects, got $projects)"
    FAIL=$((FAIL+1))
fi

# 테스트 5: global-rules.json R01~R07 검증
rule_count=$(registry_read_json "guardrails/global-rules.json" '.rules | length' 2>/dev/null)
if [ "$rule_count" = "7" ]; then
    echo "PASS: 가드레일 규칙 7개 (R01~R07)"
    PASS=$((PASS+1))
else
    echo "FAIL: 가드레일 규칙 수 오류 (expected 7, got $rule_count)"
    FAIL=$((FAIL+1))
fi

# 테스트 6: Security Policy Store 검증
pattern_count=$(registry_read_json "security/injection-patterns.json" '.patterns | length' 2>/dev/null)
if [ "$pattern_count" -gt 0 ]; then
    echo "PASS: 인젝션 패턴 ${pattern_count}개 초기화"
    PASS=$((PASS+1))
else
    echo "FAIL: 인젝션 패턴 초기화 실패"
    FAIL=$((FAIL+1))
fi

# 테스트 7: Plan Capability Map 검증
plan_cap=$(registry_read_json "plan-capabilities/capability-map.json" '.capabilities.auto_mode.required_plan' 2>/dev/null | tr -d '"')
if [ "$plan_cap" = "team" ]; then
    echo "PASS: Plan Capability Map 초기화 (auto_mode → team)"
    PASS=$((PASS+1))
else
    echo "FAIL: Plan Capability Map 오류 (expected team, got $plan_cap)"
    FAIL=$((FAIL+1))
fi

# 테스트 8: 디렉토리 구조 확인
missing=""
for d in projects profiles/defaults profiles/custom scout-history update-queue snapshots metrics \
         security ci-templates/github-actions auto-mode/type-presets schedules/type-presets \
         cloud-tasks/type-presets cloud-tasks/prompt-templates plan-capabilities; do
    if [ ! -d "$HARNESS_REGISTRY_DIR/$d" ]; then
        missing="$missing $d"
    fi
done
if [ -z "$missing" ]; then
    echo "PASS: 모든 하위 디렉토리 생성됨"
    PASS=$((PASS+1))
else
    echo "FAIL: 누락된 디렉토리:$missing"
    FAIL=$((FAIL+1))
fi

# 테스트 9: 쓰기 + 읽기 라운드트립
registry_write_locked "test-roundtrip.json" '{"key": "value", "number": 42}'
rt_val=$(registry_read_json "test-roundtrip.json" '.key' 2>/dev/null | tr -d '"')
if [ "$rt_val" = "value" ]; then
    echo "PASS: 쓰기/읽기 라운드트립 성공"
    PASS=$((PASS+1))
else
    echo "FAIL: 쓰기/읽기 라운드트립 실패 (expected 'value', got '$rt_val')"
    FAIL=$((FAIL+1))
fi

# 테스트 10: 메트릭 append
registry_append_metric "test-project" '{"tokens": 1000}'
today=$(date +%Y-%m-%d)
if [ -f "$HARNESS_REGISTRY_DIR/metrics/test-project/${today}.jsonl" ]; then
    echo "PASS: 메트릭 append 성공"
    PASS=$((PASS+1))
else
    echo "FAIL: 메트릭 append 실패"
    FAIL=$((FAIL+1))
fi

# 테스트 11: 스냅샷 생성
snap_id=$(registry_snapshot "test")
if [ -d "$HARNESS_REGISTRY_DIR/snapshots/$snap_id" ]; then
    echo "PASS: 스냅샷 생성 ($snap_id)"
    PASS=$((PASS+1))
else
    echo "FAIL: 스냅샷 생성 실패"
    FAIL=$((FAIL+1))
fi

# 테스트 12: 스키마 버전 체크
if registry_check_schema 2>/dev/null; then
    echo "PASS: 스키마 버전 일치 확인"
    PASS=$((PASS+1))
else
    echo "FAIL: 스키마 버전 불일치"
    FAIL=$((FAIL+1))
fi

# 테스트 13: 중복 초기화 시 안전 (멱등성)
registry_init 2>/dev/null
if registry_exists; then
    echo "PASS: 중복 초기화 안전 (멱등성)"
    PASS=$((PASS+1))
else
    echo "FAIL: 중복 초기화 시 문제 발생"
    FAIL=$((FAIL+1))
fi

# 정리
rm -rf "$HARNESS_REGISTRY_DIR"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 테스트 실행**

Run: `chmod +x tests/test-registry.sh && sh tests/test-registry.sh`
Expected: 13 passed, 0 failed

- [ ] **Step 3: Commit**

```bash
git add tests/test-registry.sh
git commit -m "test: add comprehensive registry initialization smoke tests (13 checks)"
```

---

### Task 10: 전체 스모크 테스트 러너 + 최종 검증

**Files:**
- Create: `tests/run-all.sh`

- [ ] **Step 1: 전체 테스트 러너 작성**

```sh
#!/bin/sh
# Phase 1 전체 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "═══════════════════════════════════════"
echo "  cc-harness Phase 1 스모크 테스트"
echo "═══════════════════════════════════════"
echo ""

TOTAL_PASS=0
TOTAL_FAIL=0
SUITES=0

for test_file in "$SCRIPT_DIR"/test-*.sh; do
    SUITES=$((SUITES+1))
    suite_name=$(basename "$test_file" .sh)
    echo "── $suite_name ──"

    if sh "$test_file" 2>/dev/null; then
        echo "  → SUITE PASSED"
    else
        echo "  → SUITE FAILED"
        TOTAL_FAIL=$((TOTAL_FAIL+1))
    fi
    echo ""
done

echo "═══════════════════════════════════════"
if [ "$TOTAL_FAIL" -eq 0 ]; then
    echo "  ALL $SUITES SUITES PASSED"
else
    echo "  $TOTAL_FAIL/$SUITES SUITES FAILED"
fi
echo "═══════════════════════════════════════"

[ "$TOTAL_FAIL" -eq 0 ] || exit 1
```

- [ ] **Step 2: 전체 테스트 실행**

Run: `chmod +x tests/run-all.sh && sh tests/run-all.sh`
Expected: ALL 5 SUITES PASSED

- [ ] **Step 3: 파일 구조 최종 확인**

Run: `find . -type f -not -path './.git/*' -not -path './docs/PART*' -not -path './cc-harness-*' | sort`
Expected: SKILL.md, core/ 4개, commands/ 22개, profiles/base.json, tests/ 6개

- [ ] **Step 4: Commit**

```bash
git add tests/run-all.sh
git commit -m "test: add Phase 1 smoke test runner (run-all.sh)"
```

- [ ] **Step 5: PROGRESS.md 업데이트 요청**

Phase 1 완료 후 PROGRESS.md를 아래와 같이 갱신해야 합니다:
```markdown
## Phase 진행
- ✅ Phase 1: 기반 구축 (커맨드 22개 + 레지스트리)
- ❌ Phase 2: 프로파일러 + 프로파일 라이브러리
...

## 마지막 세션
- 날짜: 2026-04-03
- 작업: Phase 1 완료 (SKILL.md, 22개 커맨드, 레지스트리 유틸리티, 스모크 테스트)
- 커밋: (해당 커밋 해시)

## 다음 할 일
- Phase 2 시작 (프로파일러 + 프로파일 라이브러리)
```

---

## Phase 1 스모크 테스트 기준 요약

| 대상 | 테스트 파일 | 통과 기준 |
|------|-----------|-----------|
| 레지스트리 I/O | test-registry.sh | 13개 체크 전부 PASS (초기화, 읽기/쓰기, 잠금, 스냅샷, 멱등성) |
| 가드레일 | test-guardrails.sh | 3개 체크 전부 PASS (전체 조회, 이벤트 필터, severity 필터) |
| 컨텍스트 예산 | test-context-budget.sh | 3개 체크 전부 PASS (200K/1M 계산, 예산 초과 경고) |
| 비용 추적 | test-cost-tracker.sh | 3개 체크 전부 PASS (Opus/Sonnet 가격, 캐시 히트) |
| 마이그레이션 | test-migrate.sh | 3개 체크 전부 PASS (버전 일치, 불일치 감지, 마이그레이션 실행) |
