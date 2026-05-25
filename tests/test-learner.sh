#!/bin/sh
# test-learner.sh — Phase 7 smoke tests for learner/
# Usage: sh tests/test-learner.sh

set -e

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
trap 'rm -rf "$HARNESS_REGISTRY_DIR"' EXIT

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# -------------------------------------------------------
# Test 1: collect-metrics.sh syntax
# -------------------------------------------------------
echo "Test 1: collect-metrics.sh syntax"

if sh -n "$PROJECT_ROOT/learner/collect-metrics.sh" 2>/dev/null; then
    pass "collect-metrics.sh bash syntax OK"
else
    fail "collect-metrics.sh bash syntax error"
fi

# -------------------------------------------------------
# Test 2: collect-metrics.sh with session data (stdin)
# -------------------------------------------------------
echo "Test 2: collect-metrics.sh with session data (stdin)"

SESSION_JSON='{
  "context": {"tokens_used": 150000, "tokens_limit": 200000, "usage_pct": 75, "compactions": 2},
  "cost": {"input_tokens": 80000, "output_tokens": 20000, "cache_read_tokens": 5000, "cache_write_tokens": 1000, "total_usd": 2.35, "model": "opus"},
  "auto_mode": {"enabled": true, "permissions_auto_approved": 45, "permissions_blocked": 3, "permissions_fallback_to_manual": 1, "classifier_overhead_tokens": 5000, "blocked_patterns": ["git push --force", "rm -rf /"]},
  "scheduling": {"loop_executions": 4, "loop_total_tokens": 12000, "scheduled_tasks_completed": 1},
  "background_agents": {"spawned": 2, "completed": 2, "partial_results": 0},
  "cloud_tasks": {"active": 1, "completed_runs": 5, "failed_runs": 0, "total_tokens": 30000},
  "auto_fix": {"prs_watched": 3, "ci_fixes_applied": 2, "review_comments_addressed": 1, "auto_merges": 1},
  "plan_capabilities": {"plan_type": "team"},
  "session": {"duration_seconds": 1800, "tool_calls": 42}
}'

COLLECT_OUT="$(echo "$SESSION_JSON" | sh "$PROJECT_ROOT/learner/collect-metrics.sh" test-project --json 2>/dev/null)"

if echo "$COLLECT_OUT" | jq empty 2>/dev/null; then
    pass "collect-metrics.sh produces valid JSON"
else
    fail "collect-metrics.sh output is not valid JSON"
fi

# Check key fields in output
if echo "$COLLECT_OUT" | jq -e '.project_id == "test-project"' >/dev/null 2>&1; then
    pass "project_id=test-project"
else
    fail "project_id mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.context.tokens_used == 150000' >/dev/null 2>&1; then
    pass "context.tokens_used=150000"
else
    fail "context.tokens_used mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.cost.total_usd == 2.35' >/dev/null 2>&1; then
    pass "cost.total_usd=2.35"
else
    fail "cost.total_usd mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.auto_mode.enabled == true' >/dev/null 2>&1; then
    pass "auto_mode.enabled=true"
else
    fail "auto_mode.enabled mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.auto_mode.permissions_blocked == 3' >/dev/null 2>&1; then
    pass "auto_mode.permissions_blocked=3"
else
    fail "auto_mode.permissions_blocked mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.auto_mode.blocked_patterns | length == 2' >/dev/null 2>&1; then
    pass "auto_mode.blocked_patterns has 2 entries"
else
    fail "auto_mode.blocked_patterns count mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.scheduling.loop_executions == 4' >/dev/null 2>&1; then
    pass "scheduling.loop_executions=4"
else
    fail "scheduling.loop_executions mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.background_agents.spawned == 2' >/dev/null 2>&1; then
    pass "background_agents.spawned=2"
else
    fail "background_agents.spawned mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.cloud_tasks.completed_runs == 5' >/dev/null 2>&1; then
    pass "cloud_tasks.completed_runs=5"
else
    fail "cloud_tasks.completed_runs mismatch"
fi

if echo "$COLLECT_OUT" | jq -e '.session.duration_seconds == 1800' >/dev/null 2>&1; then
    pass "session.duration_seconds=1800"
else
    fail "session.duration_seconds mismatch"
fi

# -------------------------------------------------------
# Test 3: Metric persisted to registry
# -------------------------------------------------------
echo "Test 3: Metric persisted to registry"

TODAY="$(date -u +%Y-%m-%d)"
METRIC_FILE="$HARNESS_REGISTRY_DIR/metrics/test-project/${TODAY}.jsonl"

if [ -f "$METRIC_FILE" ]; then
    pass "metric file created at metrics/test-project/${TODAY}.jsonl"
else
    fail "metric file not found"
fi

METRIC_LINES="$(wc -l < "$METRIC_FILE" | tr -d ' ')"
if [ "$METRIC_LINES" -ge 1 ]; then
    pass "metric file has $METRIC_LINES entries (>= 1)"
else
    fail "metric file is empty"
fi

# Check the metric entry is valid JSON
FIRST_LINE="$(head -1 "$METRIC_FILE")"
if echo "$FIRST_LINE" | jq empty 2>/dev/null; then
    pass "metric entry is valid JSON"
else
    fail "metric entry is not valid JSON"
fi

# -------------------------------------------------------
# Test 4: collect-metrics.sh with empty session (no stdin)
# -------------------------------------------------------
echo "Test 4: collect-metrics.sh with empty session"

EMPTY_OUT="$(echo '{}' | sh "$PROJECT_ROOT/learner/collect-metrics.sh" test-empty --json 2>/dev/null)"

if echo "$EMPTY_OUT" | jq -e '.project_id == "test-empty"' >/dev/null 2>&1; then
    pass "empty session: project_id=test-empty"
else
    fail "empty session: project_id mismatch"
fi

if echo "$EMPTY_OUT" | jq -e '.context.tokens_used == 0' >/dev/null 2>&1; then
    pass "empty session: defaults to 0 tokens"
else
    fail "empty session: did not default to 0"
fi

# -------------------------------------------------------
# Test 5: collect-metrics.sh with --session-file
# -------------------------------------------------------
echo "Test 5: collect-metrics.sh with --session-file"

SESSION_TMPFILE=$(mktemp)
echo "$SESSION_JSON" > "$SESSION_TMPFILE"

FILE_OUT="$(sh "$PROJECT_ROOT/learner/collect-metrics.sh" test-file --json --session-file "$SESSION_TMPFILE" 2>/dev/null)"
rm -f "$SESSION_TMPFILE"

if echo "$FILE_OUT" | jq -e '.cost.model == "opus"' >/dev/null 2>&1; then
    pass "--session-file: cost.model=opus"
else
    fail "--session-file: cost.model mismatch"
fi

# -------------------------------------------------------
# Test 6: analyze.py syntax
# -------------------------------------------------------
echo "Test 6: analyze.py syntax"

if python3 -c "import py_compile; py_compile.compile('$PROJECT_ROOT/learner/analyze.py', doraise=True)" 2>/dev/null; then
    pass "analyze.py python syntax OK"
else
    fail "analyze.py python syntax error"
fi

# -------------------------------------------------------
# Test 7: analyze.py with collected metrics
# -------------------------------------------------------
echo "Test 7: analyze.py with collected metrics"

# Inject a second metric so we have multiple
SESSION_JSON2='{
  "context": {"tokens_used": 180000, "tokens_limit": 200000, "usage_pct": 90, "compactions": 4},
  "cost": {"input_tokens": 100000, "output_tokens": 30000, "cache_read_tokens": 10000, "cache_write_tokens": 2000, "total_usd": 3.10, "model": "sonnet"},
  "auto_mode": {"enabled": true, "permissions_auto_approved": 60, "permissions_blocked": 5, "permissions_fallback_to_manual": 0, "classifier_overhead_tokens": 8000, "blocked_patterns": ["git push --force"]},
  "scheduling": {"loop_executions": 2, "loop_total_tokens": 8000, "scheduled_tasks_completed": 0},
  "background_agents": {"spawned": 1, "completed": 1, "partial_results": 0},
  "cloud_tasks": {"active": 0, "completed_runs": 3, "failed_runs": 1, "total_tokens": 20000},
  "auto_fix": {"prs_watched": 2, "ci_fixes_applied": 1, "review_comments_addressed": 0, "auto_merges": 0},
  "plan_capabilities": {"plan_type": "team"},
  "session": {"duration_seconds": 2400, "tool_calls": 55}
}'
echo "$SESSION_JSON2" | sh "$PROJECT_ROOT/learner/collect-metrics.sh" test-project --json >/dev/null 2>&1

ANALYSIS_OUT="$(python3 "$PROJECT_ROOT/learner/analyze.py" test-project --json 2>/dev/null)"

if echo "$ANALYSIS_OUT" | jq empty 2>/dev/null; then
    pass "analyze.py produces valid JSON"
else
    fail "analyze.py output is not valid JSON"
fi

if echo "$ANALYSIS_OUT" | jq -e '.total_sessions == 2' >/dev/null 2>&1; then
    pass "analyze.py counted 2 sessions"
else
    _cnt="$(echo "$ANALYSIS_OUT" | jq '.total_sessions' 2>/dev/null)"
    fail "analyze.py session count mismatch (got $_cnt, expected 2)"
fi

if echo "$ANALYSIS_OUT" | jq -e '.project_id == "test-project"' >/dev/null 2>&1; then
    pass "analyze.py project_id=test-project"
else
    fail "analyze.py project_id mismatch"
fi

# -------------------------------------------------------
# Test 8: analyze.py context analysis
# -------------------------------------------------------
echo "Test 8: analyze.py context analysis"

CTX_AVG="$(echo "$ANALYSIS_OUT" | jq '.context.avg_usage_pct' 2>/dev/null)"
# Should be (75 + 90) / 2 = 82.5
if [ "$(echo "$CTX_AVG" | cut -d. -f1)" -ge 80 ] 2>/dev/null; then
    pass "context avg_usage_pct=${CTX_AVG} (>= 80)"
else
    fail "context avg_usage_pct=${CTX_AVG} (expected >= 80)"
fi

CTX_MAX="$(echo "$ANALYSIS_OUT" | jq '.context.max_usage_pct' 2>/dev/null)"
if [ "$(echo "$CTX_MAX" | cut -d. -f1)" -ge 90 ] 2>/dev/null; then
    pass "context max_usage_pct=${CTX_MAX} (>= 90)"
else
    fail "context max_usage_pct=${CTX_MAX} (expected >= 90)"
fi

CTX_COMP="$(echo "$ANALYSIS_OUT" | jq '.context.total_compactions' 2>/dev/null)"
if [ "$CTX_COMP" = "6" ]; then
    pass "context total_compactions=6 (2+4)"
else
    fail "context total_compactions=${CTX_COMP} (expected 6)"
fi

# -------------------------------------------------------
# Test 9: analyze.py cost analysis
# -------------------------------------------------------
echo "Test 9: analyze.py cost analysis"

COST_TOTAL="$(echo "$ANALYSIS_OUT" | jq '.cost.total_usd' 2>/dev/null)"
# 2.35 + 3.10 = 5.45
if echo "$COST_TOTAL" | grep -q "5.45"; then
    pass "cost total_usd=5.45"
else
    fail "cost total_usd=${COST_TOTAL} (expected 5.45)"
fi

BY_MODEL_COUNT="$(echo "$ANALYSIS_OUT" | jq '.cost.by_model | length' 2>/dev/null)"
if [ "$BY_MODEL_COUNT" = "2" ]; then
    pass "cost by_model has 2 entries (opus + sonnet)"
else
    fail "cost by_model count=${BY_MODEL_COUNT} (expected 2)"
fi

# -------------------------------------------------------
# Test 10: analyze.py auto_mode analysis
# -------------------------------------------------------
echo "Test 10: analyze.py auto_mode analysis"

AM_SESSIONS="$(echo "$ANALYSIS_OUT" | jq '.auto_mode.enabled_sessions' 2>/dev/null)"
if [ "$AM_SESSIONS" = "2" ]; then
    pass "auto_mode enabled_sessions=2"
else
    fail "auto_mode enabled_sessions=${AM_SESSIONS} (expected 2)"
fi

AM_APPROVED="$(echo "$ANALYSIS_OUT" | jq '.auto_mode.total_approved' 2>/dev/null)"
# 45 + 60 = 105
if [ "$AM_APPROVED" = "105" ]; then
    pass "auto_mode total_approved=105"
else
    fail "auto_mode total_approved=${AM_APPROVED} (expected 105)"
fi

AM_BLOCKED="$(echo "$ANALYSIS_OUT" | jq '.auto_mode.total_blocked' 2>/dev/null)"
# 3 + 5 = 8
if [ "$AM_BLOCKED" = "8" ]; then
    pass "auto_mode total_blocked=8"
else
    fail "auto_mode total_blocked=${AM_BLOCKED} (expected 8)"
fi

AM_REC="$(echo "$ANALYSIS_OUT" | jq -r '.auto_mode.recommendation' 2>/dev/null)"
if [ "$AM_REC" = "healthy" ]; then
    pass "auto_mode recommendation=healthy"
else
    fail "auto_mode recommendation=${AM_REC} (expected healthy)"
fi

# Check blocked patterns aggregation
AM_PAT_COUNT="$(echo "$ANALYSIS_OUT" | jq '.auto_mode.blocked_patterns | length' 2>/dev/null)"
if [ "$AM_PAT_COUNT" -ge 1 ] 2>/dev/null; then
    pass "auto_mode blocked_patterns has ${AM_PAT_COUNT} entries (>= 1)"
else
    fail "auto_mode blocked_patterns empty"
fi

# -------------------------------------------------------
# Test 11: analyze.py scheduling analysis
# -------------------------------------------------------
echo "Test 11: analyze.py scheduling analysis"

LOOP_EXEC="$(echo "$ANALYSIS_OUT" | jq '.scheduling.total_executions' 2>/dev/null)"
# 4 + 2 = 6
if [ "$LOOP_EXEC" = "6" ]; then
    pass "scheduling total_executions=6"
else
    fail "scheduling total_executions=${LOOP_EXEC} (expected 6)"
fi

LOOP_EFF="$(echo "$ANALYSIS_OUT" | jq -r '.scheduling.cost_efficiency' 2>/dev/null)"
# (12000 + 8000) / 6 = 3333 → efficient
if [ "$LOOP_EFF" = "efficient" ]; then
    pass "scheduling cost_efficiency=efficient"
else
    fail "scheduling cost_efficiency=${LOOP_EFF} (expected efficient)"
fi

# -------------------------------------------------------
# Test 12: analyze.py on empty project
# -------------------------------------------------------
echo "Test 12: analyze.py on empty project"

EMPTY_ANALYSIS="$(python3 "$PROJECT_ROOT/learner/analyze.py" nonexistent-project --json 2>/dev/null)"

if echo "$EMPTY_ANALYSIS" | jq -e '.total_sessions == 0' >/dev/null 2>&1; then
    pass "empty project: total_sessions=0"
else
    fail "empty project: total_sessions mismatch"
fi

# -------------------------------------------------------
# Test 13: profile-updater.py syntax
# -------------------------------------------------------
echo "Test 13: profile-updater.py syntax"

if python3 -c "import py_compile; py_compile.compile('$PROJECT_ROOT/learner/profile-updater.py', doraise=True)" 2>/dev/null; then
    pass "profile-updater.py python syntax OK"
else
    fail "profile-updater.py python syntax error"
fi

# -------------------------------------------------------
# Test 14: profile-updater.py --dry-run
# -------------------------------------------------------
echo "Test 14: profile-updater.py --dry-run"

UPDATER_OUT="$(python3 "$PROJECT_ROOT/learner/profile-updater.py" test-project --json --dry-run 2>/dev/null)"

if echo "$UPDATER_OUT" | jq empty 2>/dev/null; then
    pass "profile-updater.py produces valid JSON"
else
    fail "profile-updater.py output is not valid JSON"
fi

if echo "$UPDATER_OUT" | jq -e '.project_id == "test-project"' >/dev/null 2>&1; then
    pass "profile-updater.py project_id=test-project"
else
    fail "profile-updater.py project_id mismatch"
fi

# Should have proposals (context high at 82.5%)
PROPOSAL_COUNT="$(echo "$UPDATER_OUT" | jq '.proposals | length' 2>/dev/null)"
if [ "$PROPOSAL_COUNT" -ge 1 ] 2>/dev/null; then
    pass "profile-updater.py generated ${PROPOSAL_COUNT} proposals (>= 1)"
else
    fail "profile-updater.py generated 0 proposals (expected >= 1)"
fi

# All proposals should be in preview mode (dry-run)
PREVIEW_COUNT="$(echo "$UPDATER_OUT" | jq '[.proposals[] | select(.status == "preview")] | length' 2>/dev/null)"
if [ "$PREVIEW_COUNT" = "$PROPOSAL_COUNT" ]; then
    pass "all proposals in preview status (dry-run)"
else
    fail "not all proposals in preview status"
fi

# -------------------------------------------------------
# Test 15: profile-updater.py saves proposals
# -------------------------------------------------------
echo "Test 15: profile-updater.py saves proposals"

SAVE_OUT="$(python3 "$PROJECT_ROOT/learner/profile-updater.py" test-project --json 2>/dev/null)"

SAVE_STATUS="$(echo "$SAVE_OUT" | jq -r '.proposals[0].status' 2>/dev/null)"
if [ "$SAVE_STATUS" = "saved" ]; then
    pass "proposals saved to registry"
else
    fail "proposals not saved (status=${SAVE_STATUS})"
fi

# Check proposal file exists
PROPOSALS_DIR="$HARNESS_REGISTRY_DIR/learner-proposals/test-project"
if [ -d "$PROPOSALS_DIR" ]; then
    PROP_FILES="$(ls "$PROPOSALS_DIR"/*.json 2>/dev/null | wc -l | tr -d ' ')"
    if [ "$PROP_FILES" -ge 1 ]; then
        pass "proposal file saved (${PROP_FILES} files)"
    else
        fail "no proposal files found"
    fi
else
    fail "learner-proposals directory not created"
fi

# -------------------------------------------------------
# Test 16: profile-updater.py on empty project
# -------------------------------------------------------
echo "Test 16: profile-updater.py on empty project"

EMPTY_UPDATER="$(python3 "$PROJECT_ROOT/learner/profile-updater.py" nonexistent-project --json --dry-run 2>/dev/null)"

EMPTY_PROPOSALS="$(echo "$EMPTY_UPDATER" | jq '.proposals | length' 2>/dev/null)"
if [ "$EMPTY_PROPOSALS" = "0" ]; then
    pass "empty project: 0 proposals"
else
    fail "empty project: ${EMPTY_PROPOSALS} proposals (expected 0)"
fi

# -------------------------------------------------------
# Test 17: suggest-improvements.md completeness
# -------------------------------------------------------
echo "Test 17: suggest-improvements.md completeness"

SI_FILE="$PROJECT_ROOT/learner/suggest-improvements.md"

if [ -f "$SI_FILE" ]; then
    pass "suggest-improvements.md exists"
else
    fail "suggest-improvements.md not found"
fi

SI_LINES="$(wc -l < "$SI_FILE" | tr -d ' ')"
if [ "$SI_LINES" -ge 50 ]; then
    pass "suggest-improvements.md has ${SI_LINES} lines (>= 50)"
else
    fail "suggest-improvements.md has ${SI_LINES} lines (expected >= 50)"
fi

for _kw in "컨텍스트" "비용" "Auto Mode" "스케줄링" "배경 에이전트" "Cloud Tasks" "우선순위"; do
    if grep -q "$_kw" "$SI_FILE" 2>/dev/null; then
        pass "suggest-improvements.md contains: $_kw"
    else
        fail "suggest-improvements.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 18: harness-learn.md completeness
# -------------------------------------------------------
echo "Test 18: harness-learn.md completeness"

HL_FILE="$PROJECT_ROOT/commands/harness-learn.md"

if [ -f "$HL_FILE" ]; then
    pass "harness-learn.md exists"
else
    fail "harness-learn.md not found"
fi

HL_LINES="$(wc -l < "$HL_FILE" | tr -d ' ')"
if [ "$HL_LINES" -ge 80 ]; then
    pass "harness-learn.md has ${HL_LINES} lines (>= 80)"
else
    fail "harness-learn.md has ${HL_LINES} lines (expected >= 80)"
fi

# Check it's not a stub
if grep -q "스텁" "$HL_FILE" 2>/dev/null; then
    fail "harness-learn.md still contains stub marker"
else
    pass "harness-learn.md no longer a stub"
fi

for _kw in "메트릭 수집" "분석" "개선 제안" "프로파일" "Auto Mode" "스케줄링" "배경 에이전트" "에러 처리" "dry-run" "propagate"; do
    if grep -q "$_kw" "$HL_FILE" 2>/dev/null; then
        pass "harness-learn.md contains: $_kw"
    else
        fail "harness-learn.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 19: analyze.py text output
# -------------------------------------------------------
echo "Test 19: analyze.py text output"

TEXT_OUT="$(python3 "$PROJECT_ROOT/learner/analyze.py" test-project 2>/dev/null)"

if echo "$TEXT_OUT" | grep -q "Learner Analysis"; then
    pass "text output contains header"
else
    fail "text output missing header"
fi

if echo "$TEXT_OUT" | grep -q "컨텍스트"; then
    pass "text output contains context section"
else
    fail "text output missing context section"
fi

if echo "$TEXT_OUT" | grep -q "비용"; then
    pass "text output contains cost section"
else
    fail "text output missing cost section"
fi

if echo "$TEXT_OUT" | grep -q "Auto Mode"; then
    pass "text output contains Auto Mode section"
else
    fail "text output missing Auto Mode section"
fi

# -------------------------------------------------------
# Test 20: collect-metrics.sh text output
# -------------------------------------------------------
echo "Test 20: collect-metrics.sh text output"

TEXT_COLLECT="$(echo "$SESSION_JSON" | sh "$PROJECT_ROOT/learner/collect-metrics.sh" test-text 2>/dev/null)"

if echo "$TEXT_COLLECT" | grep -q "Metric collected"; then
    pass "text output: Metric collected"
else
    fail "text output missing: Metric collected"
fi

if echo "$TEXT_COLLECT" | grep -q "Context"; then
    pass "text output: Context info present"
else
    fail "text output missing: Context info"
fi

if echo "$TEXT_COLLECT" | grep -q "Auto Mode"; then
    pass "text output: Auto Mode info present"
else
    fail "text output missing: Auto Mode info"
fi

# -------------------------------------------------------
# Test 21: Multiple metrics accumulate
# -------------------------------------------------------
echo "Test 21: Multiple metrics accumulate"

# We already have 3 entries for test-project (from test 2, 7), check line count
METRIC_LINES2="$(wc -l < "$METRIC_FILE" | tr -d ' ')"
if [ "$METRIC_LINES2" -ge 2 ]; then
    pass "metrics accumulate: ${METRIC_LINES2} entries (>= 2)"
else
    fail "metrics did not accumulate (${METRIC_LINES2} entries)"
fi

# -------------------------------------------------------
# Test 22: analyze.py --days filter
# -------------------------------------------------------
echo "Test 22: analyze.py --days filter"

DAYS_OUT="$(python3 "$PROJECT_ROOT/learner/analyze.py" test-project --json --days 1 2>/dev/null)"

if echo "$DAYS_OUT" | jq -e '.period_days == 1' >/dev/null 2>&1; then
    pass "--days 1: period_days=1"
else
    fail "--days 1: period_days mismatch"
fi

# -------------------------------------------------------
# Results
# -------------------------------------------------------

echo ""
echo "Results: $PASSED passed, $FAILED failed"
if [ "$FAILED" -gt 0 ]; then
    echo "  → SUITE FAILED"
    exit 1
else
    echo "  → SUITE PASSED"
fi
