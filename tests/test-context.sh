#!/bin/sh
# test-context.sh — Phase 8 smoke tests for context/
# Usage: sh tests/test-context.sh

# NOTE: We do NOT use set -e here so individual test failures don't abort the suite.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PASSED=0
FAILED=0

pass() {
    echo "  PASS: $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "  FAIL: $1"
    FAILED=$((FAILED + 1))
}

# Use temp registry
export HARNESS_REGISTRY_DIR=$(mktemp -d)

# Create temp project dir with realistic structure
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude/rules"
mkdir -p "$TEMP_PROJECT/.claude/hooks"

cat > "$TEMP_PROJECT/CLAUDE.md" << 'HEREDOC'
# Test Project

## 절대 규칙
- 보안 규칙 1
- 보안 규칙 2

## 개발 규칙
- 테스트 작성 필수
HEREDOC

echo "Rule 1 content" > "$TEMP_PROJECT/.claude/rules/security.md"
echo "Rule 2 content" > "$TEMP_PROJECT/.claude/rules/testing.md"

trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR"' EXIT

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# -------------------------------------------------------
# Test 1: budget-analyzer.sh syntax
# -------------------------------------------------------
echo "Test 1: budget-analyzer.sh syntax"

if sh -n "$PROJECT_ROOT/context/budget-analyzer.sh" 2>/dev/null; then
    pass "budget-analyzer.sh syntax OK"
else
    fail "budget-analyzer.sh syntax error"
fi

# -------------------------------------------------------
# Test 2: compact-manager.sh syntax
# -------------------------------------------------------
echo "Test 2: compact-manager.sh syntax"

if sh -n "$PROJECT_ROOT/context/compact-manager.sh" 2>/dev/null; then
    pass "compact-manager.sh syntax OK"
else
    fail "compact-manager.sh syntax error"
fi

# -------------------------------------------------------
# Test 3: post-compact-verify.sh syntax
# -------------------------------------------------------
echo "Test 3: post-compact-verify.sh syntax"

if sh -n "$PROJECT_ROOT/context/post-compact-verify.sh" 2>/dev/null; then
    pass "post-compact-verify.sh syntax OK"
else
    fail "post-compact-verify.sh syntax error"
fi

# -------------------------------------------------------
# Test 4: session-bridge.sh syntax
# -------------------------------------------------------
echo "Test 4: session-bridge.sh syntax"

if sh -n "$PROJECT_ROOT/context/session-bridge.sh" 2>/dev/null; then
    pass "session-bridge.sh syntax OK"
else
    fail "session-bridge.sh syntax error"
fi

# -------------------------------------------------------
# Test 5: budget-analyzer.sh --json on temp project
# -------------------------------------------------------
echo "Test 5: budget-analyzer.sh --json output"

BUDGET_OUT="$(sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$BUDGET_OUT" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "budget-analyzer.sh produces valid JSON"
else
    fail "budget-analyzer.sh output is not valid JSON"
fi

if echo "$BUDGET_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'components' in d" 2>/dev/null; then
    pass "budget output has 'components' field"
else
    fail "budget output missing 'components' field"
fi

if echo "$BUDGET_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'status' in d" 2>/dev/null; then
    pass "budget output has 'status' field"
else
    fail "budget output missing 'status' field"
fi

# -------------------------------------------------------
# Test 6: budget-analyzer.sh components present
# -------------------------------------------------------
echo "Test 6: budget-analyzer.sh component fields"

for _comp in claude_md rules mcp skill_desc auto_memory command_desc; do
    if echo "$BUDGET_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert '$_comp' in d.get('components',{})" 2>/dev/null; then
        pass "budget components contains: $_comp"
    else
        fail "budget components missing: $_comp"
    fi
done

# -------------------------------------------------------
# Test 7: budget-analyzer.sh budget calculation numbers
# -------------------------------------------------------
echo "Test 7: budget-analyzer.sh budget calculations"

if echo "$BUDGET_OUT" | python3 -c "
import sys,json
d=json.load(sys.stdin)
v = d.get('total_persistent_pct', None)
assert v is not None, 'no total_persistent_pct'
float(v)
" 2>/dev/null; then
    pass "total_persistent_pct is a number"
else
    fail "total_persistent_pct missing or not a number"
fi

if echo "$BUDGET_OUT" | python3 -c "
import sys,json
d=json.load(sys.stdin)
v = d.get('available_for_work_pct', None)
assert v is not None, 'no available_for_work_pct'
float(v)
" 2>/dev/null; then
    pass "available_for_work_pct is a number"
else
    fail "available_for_work_pct missing or not a number"
fi

# -------------------------------------------------------
# Test 8: budget-analyzer.sh --context-window flag
# -------------------------------------------------------
echo "Test 8: budget-analyzer.sh --context-window flag"

BUDGET_OUT_1M="$(sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$TEMP_PROJECT" --json --context-window 1000000 2>/dev/null)"

if echo "$BUDGET_OUT_1M" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('context_window') == 1000000" 2>/dev/null; then
    pass "--context-window 1000000 reflected in output"
else
    fail "--context-window 1000000 not reflected in output"
fi

# -------------------------------------------------------
# Test 9: compact-manager.sh pre-compact creates state file
# -------------------------------------------------------
echo "Test 9: compact-manager.sh pre-compact creates state file"

sh "$PROJECT_ROOT/context/compact-manager.sh" pre-compact "$TEMP_PROJECT" >/dev/null 2>&1

STATE_FILE="$TEMP_PROJECT/.claude/.harness-compact-state.json"
if [ -f "$STATE_FILE" ]; then
    pass "pre-compact creates .harness-compact-state.json"
else
    fail "pre-compact did not create .harness-compact-state.json"
fi

if python3 -c "import json; json.load(open('$STATE_FILE'))" 2>/dev/null; then
    pass ".harness-compact-state.json is valid JSON"
else
    fail ".harness-compact-state.json is not valid JSON"
fi

# -------------------------------------------------------
# Test 10: post-compact-verify.sh passes when state matches
# -------------------------------------------------------
echo "Test 10: post-compact-verify.sh pass result"

VERIFY_OUT="$(sh "$PROJECT_ROOT/context/post-compact-verify.sh" "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$VERIFY_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('status') in ('pass','warn')" 2>/dev/null; then
    pass "post-compact-verify returns pass or warn when state file matches"
else
    fail "post-compact-verify did not return pass/warn status"
fi

# -------------------------------------------------------
# Test 11: compact-manager.sh post-compact records to registry
# -------------------------------------------------------
echo "Test 11: compact-manager.sh post-compact records to registry"

sh "$PROJECT_ROOT/context/compact-manager.sh" post-compact "$TEMP_PROJECT" >/dev/null 2>&1

COMPACT_LOG="$HARNESS_REGISTRY_DIR/metrics/$(basename "$TEMP_PROJECT")/compaction-log.jsonl"
if [ -f "$COMPACT_LOG" ]; then
    pass "post-compact creates compaction-log.jsonl"
else
    fail "post-compact did not create compaction-log.jsonl"
fi

if [ -f "$COMPACT_LOG" ]; then
    FIRST_LOG_LINE="$(head -1 "$COMPACT_LOG")"
    if echo "$FIRST_LOG_LINE" | python3 -c "import sys,json; json.loads(sys.stdin.read())" 2>/dev/null; then
        pass "compaction-log.jsonl entry is valid JSON"
    else
        fail "compaction-log.jsonl entry is not valid JSON"
    fi
fi

# -------------------------------------------------------
# Test 12: compact-manager.sh compact-status JSON output
# -------------------------------------------------------
echo "Test 12: compact-manager.sh compact-status"

STATUS_OUT="$(sh "$PROJECT_ROOT/context/compact-manager.sh" compact-status "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$STATUS_OUT" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "compact-status produces valid JSON"
else
    fail "compact-status output is not valid JSON"
fi

if echo "$STATUS_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'success_rate' in d" 2>/dev/null; then
    pass "compact-status has 'success_rate' field"
else
    fail "compact-status missing 'success_rate' field"
fi

# -------------------------------------------------------
# Test 13: compact-manager.sh recommend at 75% (warning)
# -------------------------------------------------------
echo "Test 13: compact-manager.sh recommend --context-pct 75"

RECOMMEND_75="$(sh "$PROJECT_ROOT/context/compact-manager.sh" recommend "$TEMP_PROJECT" --context-pct 75 --json 2>/dev/null)"

if echo "$RECOMMEND_75" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('level') == 'warn'" 2>/dev/null; then
    pass "recommend at 75% returns level=warn"
else
    _lvl="$(echo "$RECOMMEND_75" | python3 -c "import sys,json; print(json.load(sys.stdin).get('level','?'))" 2>/dev/null)"
    fail "recommend at 75% level='$_lvl' (expected warn)"
fi

# -------------------------------------------------------
# Test 14: compact-manager.sh recommend at 30% (ok)
# -------------------------------------------------------
echo "Test 14: compact-manager.sh recommend --context-pct 30"

RECOMMEND_30="$(sh "$PROJECT_ROOT/context/compact-manager.sh" recommend "$TEMP_PROJECT" --context-pct 30 --json 2>/dev/null)"

if echo "$RECOMMEND_30" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('level') == 'ok'" 2>/dev/null; then
    pass "recommend at 30% returns level=ok"
else
    _lvl="$(echo "$RECOMMEND_30" | python3 -c "import sys,json; print(json.load(sys.stdin).get('level','?'))" 2>/dev/null)"
    fail "recommend at 30% level='$_lvl' (expected ok)"
fi

# -------------------------------------------------------
# Test 15: compact-manager.sh generate-reinject
# -------------------------------------------------------
echo "Test 15: compact-manager.sh generate-reinject"

sh "$PROJECT_ROOT/context/compact-manager.sh" generate-reinject "$TEMP_PROJECT" >/dev/null 2>&1

REINJECT_FILE="$TEMP_PROJECT/.claude/hooks/post-compact-reinject.sh"
if [ -f "$REINJECT_FILE" ]; then
    pass "generate-reinject creates post-compact-reinject.sh"
else
    fail "generate-reinject did not create post-compact-reinject.sh"
fi

if [ -x "$REINJECT_FILE" ]; then
    pass "post-compact-reinject.sh is executable"
else
    fail "post-compact-reinject.sh is not executable"
fi

# -------------------------------------------------------
# Test 16: post-compact-verify.sh fails without state file
# -------------------------------------------------------
echo "Test 16: post-compact-verify.sh fails without state file"

TEMP_NOSTATE=$(mktemp -d)
mkdir -p "$TEMP_NOSTATE/.claude"

VERIFY_FAIL_OUT="$(sh "$PROJECT_ROOT/context/post-compact-verify.sh" "$TEMP_NOSTATE" --json 2>/dev/null || true)"

if echo "$VERIFY_FAIL_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('status') == 'fail'" 2>/dev/null; then
    pass "post-compact-verify returns status=fail without state file"
else
    _st="$(echo "$VERIFY_FAIL_OUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','?'))" 2>/dev/null)"
    fail "post-compact-verify status='$_st' (expected fail)"
fi

rm -rf "$TEMP_NOSTATE"

# -------------------------------------------------------
# Test 17: post-compact-verify.sh passes with matching state
# -------------------------------------------------------
echo "Test 17: post-compact-verify.sh passes with matching state"

VERIFY_PASS_OUT="$(sh "$PROJECT_ROOT/context/post-compact-verify.sh" "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$VERIFY_PASS_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('status') in ('pass','warn')" 2>/dev/null; then
    pass "post-compact-verify status=pass/warn with matching state"
else
    fail "post-compact-verify did not return pass/warn with valid state"
fi

# -------------------------------------------------------
# Test 18: session-bridge.sh create-progress
# -------------------------------------------------------
echo "Test 18: session-bridge.sh create-progress"

TEMP_SB=$(mktemp -d)
mkdir -p "$TEMP_SB/.claude"

sh "$PROJECT_ROOT/context/session-bridge.sh" create-progress "$TEMP_SB" >/dev/null 2>&1

if [ -f "$TEMP_SB/PROGRESS.md" ]; then
    pass "create-progress creates PROGRESS.md"
else
    fail "create-progress did not create PROGRESS.md"
fi

if grep -q "PROGRESS" "$TEMP_SB/PROGRESS.md" 2>/dev/null; then
    pass "PROGRESS.md has template content"
else
    fail "PROGRESS.md missing template content"
fi

# -------------------------------------------------------
# Test 19: session-bridge.sh create-progress is idempotent
# -------------------------------------------------------
echo "Test 19: session-bridge.sh create-progress idempotent"

MTIME1="$(stat -f '%m' "$TEMP_SB/PROGRESS.md" 2>/dev/null || stat -c '%Y' "$TEMP_SB/PROGRESS.md" 2>/dev/null)"
sh "$PROJECT_ROOT/context/session-bridge.sh" create-progress "$TEMP_SB" >/dev/null 2>&1
MTIME2="$(stat -f '%m' "$TEMP_SB/PROGRESS.md" 2>/dev/null || stat -c '%Y' "$TEMP_SB/PROGRESS.md" 2>/dev/null)"

if [ "$MTIME1" = "$MTIME2" ]; then
    pass "create-progress idempotent (no overwrite)"
else
    fail "create-progress overwrote existing PROGRESS.md"
fi

# -------------------------------------------------------
# Test 20: session-bridge.sh update-progress updates timestamp
# -------------------------------------------------------
echo "Test 20: session-bridge.sh update-progress"

sh "$PROJECT_ROOT/context/session-bridge.sh" update-progress "$TEMP_SB" >/dev/null 2>&1

if grep -q "^## 마지막 세션:" "$TEMP_SB/PROGRESS.md" 2>/dev/null; then
    pass "update-progress updates 마지막 세션 timestamp"
else
    fail "update-progress did not update timestamp in PROGRESS.md"
fi

# -------------------------------------------------------
# Test 21: session-bridge.sh create-handoff
# -------------------------------------------------------
echo "Test 21: session-bridge.sh create-handoff"

sh "$PROJECT_ROOT/context/session-bridge.sh" create-handoff "$TEMP_SB" >/dev/null 2>&1

if [ -f "$TEMP_SB/SESSION-HANDOFF.md" ]; then
    pass "create-handoff creates SESSION-HANDOFF.md"
else
    fail "create-handoff did not create SESSION-HANDOFF.md"
fi

for _section in "이번 세션 완료" "미완료 / 다음 할 일" "주의사항" "관련 파일"; do
    if grep -q "$_section" "$TEMP_SB/SESSION-HANDOFF.md" 2>/dev/null; then
        pass "SESSION-HANDOFF.md has section: $_section"
    else
        fail "SESSION-HANDOFF.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 22: session-bridge.sh load-session with files
# -------------------------------------------------------
echo "Test 22: session-bridge.sh load-session with files"

LOAD_OUT="$(sh "$PROJECT_ROOT/context/session-bridge.sh" load-session "$TEMP_SB" 2>/dev/null)"

if echo "$LOAD_OUT" | grep -q "세션\|session\|PROGRESS\|마지막"; then
    pass "load-session outputs compact summary when files exist"
else
    fail "load-session did not output session summary"
fi

# -------------------------------------------------------
# Test 23: session-bridge.sh load-session on empty dir
# -------------------------------------------------------
echo "Test 23: session-bridge.sh load-session on empty dir"

TEMP_EMPTY_SB=$(mktemp -d)
LOAD_EMPTY_OUT="$(sh "$PROJECT_ROOT/context/session-bridge.sh" load-session "$TEMP_EMPTY_SB" 2>/dev/null)"

if echo "$LOAD_EMPTY_OUT" | grep -q "첫 세션"; then
    pass "load-session on empty dir outputs '첫 세션입니다'"
else
    fail "load-session on empty dir did not output first-session message"
fi

rm -rf "$TEMP_EMPTY_SB"

# -------------------------------------------------------
# Test 24: session-bridge.sh status JSON output
# -------------------------------------------------------
echo "Test 24: session-bridge.sh status --json"

STATUS_SB_OUT="$(sh "$PROJECT_ROOT/context/session-bridge.sh" status "$TEMP_SB" --json 2>/dev/null)"

if echo "$STATUS_SB_OUT" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "session-bridge status produces valid JSON"
else
    fail "session-bridge status output is not valid JSON"
fi

if echo "$STATUS_SB_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'progress_exists' in d" 2>/dev/null; then
    pass "session-bridge status has 'progress_exists' field"
else
    fail "session-bridge status missing 'progress_exists' field"
fi

rm -rf "$TEMP_SB"

# -------------------------------------------------------
# Test 25: optimize-suggestions.md completeness
# -------------------------------------------------------
echo "Test 25: optimize-suggestions.md completeness"

OS_FILE="$PROJECT_ROOT/context/optimize-suggestions.md"

if [ -f "$OS_FILE" ]; then
    pass "optimize-suggestions.md exists"
else
    fail "optimize-suggestions.md not found"
fi

# Check frontmatter
if head -5 "$OS_FILE" | grep -q "^name:\|^description:" 2>/dev/null; then
    pass "optimize-suggestions.md has frontmatter"
else
    fail "optimize-suggestions.md missing frontmatter"
fi

for _kw in "상시 토큰" "컴팩션" "MCP" "auto-memory" "제약사항"; do
    if grep -q "$_kw" "$OS_FILE" 2>/dev/null; then
        pass "optimize-suggestions.md contains: $_kw"
    else
        fail "optimize-suggestions.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 26: harness-context.md completeness
# -------------------------------------------------------
echo "Test 26: harness-context.md completeness"

HC_FILE="$PROJECT_ROOT/commands/harness-context.md"

if [ -f "$HC_FILE" ]; then
    pass "harness-context.md exists"
else
    fail "harness-context.md not found"
fi

if grep -q "Phase 8에서 구현" "$HC_FILE" 2>/dev/null; then
    fail "harness-context.md still a stub (contains 'Phase 8에서 구현')"
else
    pass "harness-context.md no longer a stub"
fi

for _kw in "예산 분석" "컴팩션" "세션 브릿지" "최적화" "히스토리" "에러 처리" "dry-run"; do
    if grep -q "$_kw" "$HC_FILE" 2>/dev/null; then
        pass "harness-context.md contains: $_kw"
    else
        fail "harness-context.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 27: harness-context.md has all expected sections
# -------------------------------------------------------
echo "Test 27: harness-context.md expected sections"

for _section in "실행 흐름" "에러 처리" "옵션" "연동 커맨드"; do
    if grep -q "## $  _section\|## $_section" "$HC_FILE" 2>/dev/null || grep -q "$_section" "$HC_FILE" 2>/dev/null; then
        pass "harness-context.md has section: $_section"
    else
        fail "harness-context.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 28: harness-catchup.md completeness
# -------------------------------------------------------
echo "Test 28: harness-catchup.md completeness"

HCU_FILE="$PROJECT_ROOT/commands/harness-catchup.md"

if [ -f "$HCU_FILE" ]; then
    pass "harness-catchup.md exists"
else
    fail "harness-catchup.md not found"
fi

if grep -q "Phase 8에서 구현" "$HCU_FILE" 2>/dev/null; then
    fail "harness-catchup.md still a stub"
else
    pass "harness-catchup.md no longer a stub"
fi

for _kw in "PROGRESS" "SESSION-HANDOFF" "watchPaths" "git" "에러 처리" "auto-memory"; do
    if grep -q "$_kw" "$HCU_FILE" 2>/dev/null; then
        pass "harness-catchup.md contains: $_kw"
    else
        fail "harness-catchup.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 29: harness-catchup.md expected sections
# -------------------------------------------------------
echo "Test 29: harness-catchup.md expected sections"

for _section in "실행 흐름" "에러 처리" "옵션" "연동 커맨드"; do
    if grep -q "$_section" "$HCU_FILE" 2>/dev/null; then
        pass "harness-catchup.md has section: $_section"
    else
        fail "harness-catchup.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 30: Integration — budget-analyzer → registry entry
# -------------------------------------------------------
echo "Test 30: Integration — budget-analyzer creates registry entry"

sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$TEMP_PROJECT" --json \
    --project-id "integration-test" >/dev/null 2>&1

EFFICIENCY_FILE="$HARNESS_REGISTRY_DIR/metrics/integration-test/context-efficiency.json"
if [ -f "$EFFICIENCY_FILE" ]; then
    pass "budget-analyzer creates metrics/{project_id}/context-efficiency.json"
else
    fail "budget-analyzer did not create context-efficiency.json in registry"
fi

if [ -f "$EFFICIENCY_FILE" ]; then
    if python3 -c "import json; json.load(open('$EFFICIENCY_FILE'))" 2>/dev/null; then
        pass "context-efficiency.json is valid JSON"
    else
        fail "context-efficiency.json is not valid JSON"
    fi
fi

# -------------------------------------------------------
# Test 31: Integration — pre-compact + post-compact
# -------------------------------------------------------
echo "Test 31: Integration — pre-compact + post-compact together"

TEMP_INT=$(mktemp -d)
mkdir -p "$TEMP_INT/.claude/rules"
echo "# Integration CLAUDE.md" > "$TEMP_INT/CLAUDE.md"
echo "rule content" > "$TEMP_INT/.claude/rules/rule1.md"

sh "$PROJECT_ROOT/context/compact-manager.sh" pre-compact "$TEMP_INT" >/dev/null 2>&1
sh "$PROJECT_ROOT/context/compact-manager.sh" post-compact "$TEMP_INT" >/dev/null 2>&1

INT_PROJ_ID="$(basename "$TEMP_INT")"

INT_STATE_FILE="$TEMP_INT/.claude/.harness-compact-state.json"
if [ -f "$INT_STATE_FILE" ]; then
    pass "integration: state file created by pre-compact"
else
    fail "integration: state file missing after pre-compact"
fi

INT_LOG_FILE="$HARNESS_REGISTRY_DIR/metrics/$INT_PROJ_ID/compaction-log.jsonl"
if [ -f "$INT_LOG_FILE" ]; then
    pass "integration: compaction-log.jsonl created by post-compact"
else
    fail "integration: compaction-log.jsonl missing after post-compact"
fi

if [ -f "$INT_STATE_FILE" ] && [ -f "$INT_LOG_FILE" ]; then
    pass "integration: both state file AND compaction log present"
fi

rm -rf "$TEMP_INT"

# -------------------------------------------------------
# Results
# -------------------------------------------------------

echo ""
echo "Results: $PASSED passed, $FAILED failed"
if [ "$FAILED" -gt 0 ]; then
    echo "  -> SUITE FAILED"
    exit 1
else
    echo "  -> SUITE PASSED"
fi
