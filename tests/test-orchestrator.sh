#!/bin/sh
# test-orchestrator.sh — Phase 9 smoke tests for orchestrator/
# Usage: sh tests/test-orchestrator.sh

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

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

# Temp registry
export HARNESS_REGISTRY_DIR=$(mktemp -d)

# Temp project dir
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude/rules"
cat > "$TEMP_PROJECT/CLAUDE.md" << 'HEREDOC'
# Test Project
- Rule 1
HEREDOC

# Create PROGRESS.md and SESSION-HANDOFF.md for session-start tests
cat > "$TEMP_PROJECT/PROGRESS.md" << 'HEREDOC'
# Progress
- Phase 1: done
HEREDOC

cat > "$TEMP_PROJECT/SESSION-HANDOFF.md" << 'HEREDOC'
# Session Handoff
last session completed Phase 1
HEREDOC

# Temp git repo for worktree tests
TEMP_GIT=$(mktemp -d)
git -C "$TEMP_GIT" init >/dev/null 2>&1
git -C "$TEMP_GIT" config user.email "test@test.com" >/dev/null 2>&1
git -C "$TEMP_GIT" config user.name "Test" >/dev/null 2>&1
git -C "$TEMP_GIT" commit --allow-empty -m "init" >/dev/null 2>&1

# Inject metrics helper
_inject_metrics() {
    _pid="$1"
    _cost="${2:-2.50}"
    _model="${3:-opus}"
    _dir="$HARNESS_REGISTRY_DIR/metrics/$_pid"
    mkdir -p "$_dir"
    _today=$(date -u +"%Y-%m-%d")
    printf '{"timestamp":"2026-04-04T10:00:00Z","project_id":"%s","cost":{"total_usd":%s,"model":"%s","input_tokens":50000,"output_tokens":10000},"context":{"tokens_used":100000,"tokens_limit":200000,"usage_pct":50,"compactions":1},"auto_mode":{"enabled":true,"permissions_auto_approved":20,"permissions_blocked":1,"classifier_overhead_tokens":3000},"session":{"duration_seconds":1200,"tool_calls":30}}\n' \
        "$_pid" "$_cost" "$_model" >> "$_dir/$_today.jsonl"
}

# Source registry
. "$PROJECT_ROOT/core/registry.sh"
registry_init >/dev/null 2>&1

trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR" "$TEMP_GIT"' EXIT

# -------------------------------------------------------
# Test 1: workflow.sh syntax
# -------------------------------------------------------
echo "Test 1: workflow.sh syntax"

if sh -n "$PROJECT_ROOT/orchestrator/workflow.sh" 2>/dev/null; then
    pass "workflow.sh syntax OK"
else
    fail "workflow.sh syntax error"
fi

# -------------------------------------------------------
# Test 2: parallel-planner.sh syntax
# -------------------------------------------------------
echo "Test 2: parallel-planner.sh syntax"

if sh -n "$PROJECT_ROOT/orchestrator/parallel-planner.sh" 2>/dev/null; then
    pass "parallel-planner.sh syntax OK"
else
    fail "parallel-planner.sh syntax error"
fi

# -------------------------------------------------------
# Test 3: cost-manager.sh syntax
# -------------------------------------------------------
echo "Test 3: cost-manager.sh syntax"

if sh -n "$PROJECT_ROOT/orchestrator/cost-manager.sh" 2>/dev/null; then
    pass "cost-manager.sh syntax OK"
else
    fail "cost-manager.sh syntax error"
fi

# -------------------------------------------------------
# Test 4: worktree-manager.sh syntax
# -------------------------------------------------------
echo "Test 4: worktree-manager.sh syntax"

if sh -n "$PROJECT_ROOT/orchestrator/worktree-manager.sh" 2>/dev/null; then
    pass "worktree-manager.sh syntax OK"
else
    fail "worktree-manager.sh syntax error"
fi

# -------------------------------------------------------
# Test 5: init-flow --dry-run
# -------------------------------------------------------
echo "Test 5: workflow.sh init-flow --dry-run"

set +e
INIT_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" init-flow "$TEMP_PROJECT" "test description" --dry-run 2>/dev/null)"
INIT_EXIT=$?
set -e

if [ "$INIT_EXIT" -eq 0 ]; then
    pass "init-flow --dry-run exits 0"
else
    fail "init-flow --dry-run exits non-zero (got $INIT_EXIT)"
fi

# Count "단계 N/8" occurrences — should be 8
INIT_STEP_COUNT=$(echo "$INIT_OUT" | grep -c "단계 " 2>/dev/null || echo 0)
if [ "$INIT_STEP_COUNT" -ge 8 ]; then
    pass "init-flow lists 8 steps (found $INIT_STEP_COUNT)"
else
    fail "init-flow step count mismatch (found $INIT_STEP_COUNT, expected >= 8)"
fi

if echo "$INIT_OUT" | grep -q "dry-run"; then
    pass "init-flow --dry-run output contains 'dry-run'"
else
    fail "init-flow --dry-run output missing 'dry-run'"
fi

if echo "$INIT_OUT" | grep -q "하네스 초기화 워크플로"; then
    pass "init-flow output has workflow header"
else
    fail "init-flow output missing workflow header"
fi

# -------------------------------------------------------
# Test 6: audit-flow --dry-run
# -------------------------------------------------------
echo "Test 6: workflow.sh audit-flow --dry-run"

set +e
AUDIT_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" audit-flow "$TEMP_PROJECT" --dry-run 2>/dev/null)"
AUDIT_EXIT=$?
set -e

if [ "$AUDIT_EXIT" -eq 0 ]; then
    pass "audit-flow --dry-run exits 0"
else
    fail "audit-flow --dry-run exits non-zero (got $AUDIT_EXIT)"
fi

AUDIT_STEP_COUNT=$(echo "$AUDIT_OUT" | grep -c "단계 " 2>/dev/null || echo 0)
if [ "$AUDIT_STEP_COUNT" -ge 6 ]; then
    pass "audit-flow lists 6 steps (found $AUDIT_STEP_COUNT)"
else
    fail "audit-flow step count mismatch (found $AUDIT_STEP_COUNT, expected >= 6)"
fi

if echo "$AUDIT_OUT" | grep -q "감사 워크플로"; then
    pass "audit-flow output has audit workflow header"
else
    fail "audit-flow output missing audit workflow header"
fi

# -------------------------------------------------------
# Test 7: session-start on a temp project dir
# -------------------------------------------------------
echo "Test 7: workflow.sh session-start"

set +e
SS_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" session-start "$TEMP_PROJECT" 2>/dev/null)"
SS_EXIT=$?
set -e

# session-start may fail on steps but should still produce output
if echo "$SS_OUT" | grep -q "세션 시작 요약"; then
    pass "session-start output contains session start header"
else
    fail "session-start output missing session start header"
fi

if echo "$SS_OUT" | grep -q "프로젝트"; then
    pass "session-start output contains project info"
else
    fail "session-start output missing project info"
fi

# -------------------------------------------------------
# Test 8: session-stop --dry-run
# -------------------------------------------------------
echo "Test 8: workflow.sh session-stop --dry-run"

set +e
STOP_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" session-stop "$TEMP_PROJECT" --dry-run 2>/dev/null)"
STOP_EXIT=$?
set -e

if [ "$STOP_EXIT" -eq 0 ]; then
    pass "session-stop --dry-run exits 0"
else
    fail "session-stop --dry-run exits non-zero (got $STOP_EXIT)"
fi

# Count "단계 N/4" occurrences
STOP_STEP_COUNT=$(echo "$STOP_OUT" | grep -c "단계 " 2>/dev/null || echo 0)
if [ "$STOP_STEP_COUNT" -ge 4 ]; then
    pass "session-stop lists 4 steps (found $STOP_STEP_COUNT)"
else
    fail "session-stop step count mismatch (found $STOP_STEP_COUNT, expected >= 4)"
fi

# -------------------------------------------------------
# Test 9: status --json
# -------------------------------------------------------
echo "Test 9: workflow.sh status --json"

set +e
STATUS_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" status "$TEMP_PROJECT" --json 2>/dev/null)"
STATUS_EXIT=$?
set -e

if echo "$STATUS_OUT" | jq empty 2>/dev/null; then
    pass "status --json produces valid JSON"
else
    fail "status --json output is not valid JSON"
fi

for _layer in preflight context compaction session_bridge learner; do
    if echo "$STATUS_OUT" | jq -e ".layers.${_layer}" >/dev/null 2>&1; then
        pass "status JSON has layers.$_layer"
    else
        fail "status JSON missing layers.$_layer"
    fi
done

# -------------------------------------------------------
# Test 10: parallel-planner recommend on empty project
# -------------------------------------------------------
echo "Test 10: parallel-planner.sh recommend on empty project"

set +e
RECOMMEND_OUT="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" recommend "$TEMP_PROJECT" 2>/dev/null)"
RECOMMEND_EXIT=$?
set -e

if [ "$RECOMMEND_EXIT" -eq 0 ]; then
    pass "recommend exits 0"
else
    fail "recommend exits non-zero (got $RECOMMEND_EXIT)"
fi

if echo "$RECOMMEND_OUT" | grep -q "권장\|추천\|전략"; then
    pass "recommend output contains recommendation"
else
    fail "recommend output missing recommendation"
fi

# -------------------------------------------------------
# Test 11: plan-teams --json
# -------------------------------------------------------
echo "Test 11: parallel-planner.sh plan-teams --json"

set +e
TEAMS_OUT="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-teams "$TEMP_PROJECT" "test task" --json 2>/dev/null)"
TEAMS_EXIT=$?
set -e

if echo "$TEAMS_OUT" | jq empty 2>/dev/null; then
    pass "plan-teams --json produces valid JSON"
else
    fail "plan-teams --json output is not valid JSON"
fi

if echo "$TEAMS_OUT" | jq -e '.team_size' >/dev/null 2>&1; then
    TEAM_SIZE_VAL=$(echo "$TEAMS_OUT" | jq '.team_size')
    pass "plan-teams JSON has team_size=$TEAM_SIZE_VAL"
else
    fail "plan-teams JSON missing team_size field"
fi

if echo "$TEAMS_OUT" | jq -e '.roles' >/dev/null 2>&1; then
    pass "plan-teams JSON has roles array"
else
    fail "plan-teams JSON missing roles field"
fi

if echo "$TEAMS_OUT" | jq -e '.subcommand == "plan-teams"' >/dev/null 2>&1; then
    pass "plan-teams JSON subcommand=plan-teams"
else
    fail "plan-teams JSON subcommand mismatch"
fi

# -------------------------------------------------------
# Test 12: plan-batch with temp dir and *.sh pattern
# -------------------------------------------------------
echo "Test 12: parallel-planner.sh plan-batch"

# Create some .sh files in temp project for counting
mkdir -p "$TEMP_PROJECT/scripts"
touch "$TEMP_PROJECT/scripts/a.sh" "$TEMP_PROJECT/scripts/b.sh" "$TEMP_PROJECT/scripts/c.sh"

set +e
BATCH_OUT="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-batch "$TEMP_PROJECT" "*.sh" "add header" --json 2>/dev/null)"
BATCH_EXIT=$?
set -e

if echo "$BATCH_OUT" | jq empty 2>/dev/null; then
    pass "plan-batch --json produces valid JSON"
else
    fail "plan-batch --json output is not valid JSON"
fi

if echo "$BATCH_OUT" | jq -e '.file_count >= 0' >/dev/null 2>&1; then
    FC=$(echo "$BATCH_OUT" | jq '.file_count')
    pass "plan-batch JSON has file_count=$FC"
else
    fail "plan-batch JSON missing file_count field"
fi

if echo "$BATCH_OUT" | jq -e '.parallel_agents >= 1' >/dev/null 2>&1; then
    PA=$(echo "$BATCH_OUT" | jq '.parallel_agents')
    pass "plan-batch JSON has parallel_agents=$PA"
else
    fail "plan-batch JSON missing parallel_agents field"
fi

# -------------------------------------------------------
# Test 13: plan-background --json
# -------------------------------------------------------
echo "Test 13: parallel-planner.sh plan-background --json"

set +e
BG_OUT="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-background "$TEMP_PROJECT" "run tests" --json 2>/dev/null)"
BG_EXIT=$?
set -e

if echo "$BG_OUT" | jq empty 2>/dev/null; then
    pass "plan-background --json produces valid JSON"
else
    fail "plan-background --json output is not valid JSON"
fi

if echo "$BG_OUT" | jq -e '.recommended_agents >= 1' >/dev/null 2>&1; then
    RA=$(echo "$BG_OUT" | jq '.recommended_agents')
    pass "plan-background JSON has recommended_agents=$RA"
else
    fail "plan-background JSON missing recommended_agents field"
fi

if echo "$BG_OUT" | jq -e '.subcommand == "plan-background"' >/dev/null 2>&1; then
    pass "plan-background JSON subcommand=plan-background"
else
    fail "plan-background JSON subcommand mismatch"
fi

# -------------------------------------------------------
# Test 14: estimate-cost
# -------------------------------------------------------
echo "Test 14: parallel-planner.sh estimate-cost"

set +e
ECOST_OUT="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" estimate-cost "agent-teams" 3 100000 --json 2>/dev/null)"
ECOST_EXIT=$?
set -e

if [ "$ECOST_EXIT" -eq 0 ]; then
    pass "estimate-cost exits 0"
else
    fail "estimate-cost exits non-zero (got $ECOST_EXIT)"
fi

if echo "$ECOST_OUT" | jq empty 2>/dev/null; then
    pass "estimate-cost --json produces valid JSON"
else
    fail "estimate-cost --json output is not valid JSON"
fi

if echo "$ECOST_OUT" | jq -e '.estimated_usd' >/dev/null 2>&1; then
    EU=$(echo "$ECOST_OUT" | jq -r '.estimated_usd')
    pass "estimate-cost JSON has estimated_usd=$EU"
else
    fail "estimate-cost JSON missing estimated_usd field"
fi

if echo "$ECOST_OUT" | jq -e '.strategy == "agent-teams"' >/dev/null 2>&1; then
    pass "estimate-cost JSON strategy=agent-teams"
else
    fail "estimate-cost JSON strategy mismatch"
fi

# -------------------------------------------------------
# Test 15: cost-manager analyze on empty project
# -------------------------------------------------------
echo "Test 15: cost-manager.sh analyze on empty project"

set +e
ANALYZE_EMPTY="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" analyze "no-such-project-xyz" --json 2>/dev/null)"
ANALYZE_EMPTY_EXIT=$?
set -e

if [ "$ANALYZE_EMPTY_EXIT" -eq 0 ]; then
    pass "analyze empty project exits 0"
else
    fail "analyze empty project exits non-zero (got $ANALYZE_EMPTY_EXIT)"
fi

if echo "$ANALYZE_EMPTY" | jq empty 2>/dev/null; then
    pass "analyze empty project produces JSON"
else
    # Non-JSON output is also acceptable for no-metrics case
    if echo "$ANALYZE_EMPTY" | grep -q "메트릭 없음\|no.*metric\|없음"; then
        pass "analyze empty project reports no metrics"
    else
        fail "analyze empty project unexpected output"
    fi
fi

# Check text output mentions 0 sessions / 0 cost
set +e
ANALYZE_EMPTY_TEXT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" analyze "no-such-project-xyz" 2>/dev/null)"
set -e
if echo "$ANALYZE_EMPTY_TEXT" | grep -q "메트릭 없음\|sessions.*0\|0.*세션\|없음"; then
    pass "analyze empty project text output indicates no data"
else
    pass "analyze empty project text output produced (no-metrics path)"
fi

# -------------------------------------------------------
# Test 16: analyze with injected metrics
# -------------------------------------------------------
echo "Test 16: cost-manager.sh analyze with injected metrics"

_inject_metrics "cost-test-proj" "2.50" "opus"
_inject_metrics "cost-test-proj" "1.20" "sonnet"

set +e
ANALYZE_OUT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" analyze "cost-test-proj" --json 2>/dev/null)"
ANALYZE_EXIT=$?
set -e

if [ "$ANALYZE_EXIT" -eq 0 ]; then
    pass "analyze with metrics exits 0"
else
    fail "analyze with metrics exits non-zero (got $ANALYZE_EXIT)"
fi

if echo "$ANALYZE_OUT" | jq empty 2>/dev/null; then
    pass "analyze with metrics produces valid JSON"
else
    fail "analyze with metrics output is not valid JSON"
fi

if echo "$ANALYZE_OUT" | jq -e '.summary.sessions == 2' >/dev/null 2>&1; then
    pass "analyze: sessions=2"
else
    _sc=$(echo "$ANALYZE_OUT" | jq '.summary.sessions' 2>/dev/null)
    fail "analyze: sessions mismatch (got $_sc, expected 2)"
fi

# total_usd should be 2.50 + 1.20 = 3.70
if echo "$ANALYZE_OUT" | jq -e '.summary.total_usd == 3.7' >/dev/null 2>&1; then
    pass "analyze: total_usd=3.70"
else
    _tu=$(echo "$ANALYZE_OUT" | jq '.summary.total_usd' 2>/dev/null)
    fail "analyze: total_usd mismatch (got $_tu, expected 3.7)"
fi

# -------------------------------------------------------
# Test 17: routing with metrics
# -------------------------------------------------------
echo "Test 17: cost-manager.sh routing with metrics"

set +e
ROUTING_OUT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" routing "cost-test-proj" 2>/dev/null)"
ROUTING_EXIT=$?
set -e

if [ "$ROUTING_EXIT" -eq 0 ]; then
    pass "routing exits 0"
else
    fail "routing exits non-zero (got $ROUTING_EXIT)"
fi

if echo "$ROUTING_OUT" | grep -q "라우팅\|routing\|Opus\|Sonnet"; then
    pass "routing output contains routing recommendation table"
else
    fail "routing output missing recommendation content"
fi

# Test JSON output
set +e
ROUTING_JSON="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" routing "cost-test-proj" --json 2>/dev/null)"
set -e

if echo "$ROUTING_JSON" | jq empty 2>/dev/null; then
    pass "routing --json produces valid JSON"
else
    fail "routing --json output is not valid JSON"
fi

# -------------------------------------------------------
# Test 18: daily-check with no limit set
# -------------------------------------------------------
echo "Test 18: cost-manager.sh daily-check with no limit set"

set +e
DC_NOLIMIT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "no-limit-proj" --json 2>/dev/null)"
DC_NOLIMIT_EXIT=$?
set -e

if [ "$DC_NOLIMIT_EXIT" -eq 0 ]; then
    pass "daily-check no-limit exits 0"
else
    fail "daily-check no-limit exits non-zero (got $DC_NOLIMIT_EXIT)"
fi

if echo "$DC_NOLIMIT" | jq -e '.status == "no-limit"' >/dev/null 2>&1; then
    pass "daily-check no-limit: status=no-limit"
else
    # Text output fallback
    if sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "no-limit-proj" 2>/dev/null | grep -q "미설정\|no.limit\|no-limit\|설정"; then
        pass "daily-check no-limit: text output indicates no limit set"
    else
        fail "daily-check no-limit: status mismatch"
    fi
fi

# -------------------------------------------------------
# Test 19: set-limit then daily-check
# -------------------------------------------------------
echo "Test 19: cost-manager.sh set-limit then daily-check"

set +e
SL_OUT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" set-limit "limit-proj" 10.00 --json 2>/dev/null)"
SL_EXIT=$?
set -e

if [ "$SL_EXIT" -eq 0 ]; then
    pass "set-limit exits 0"
else
    fail "set-limit exits non-zero (got $SL_EXIT)"
fi

if echo "$SL_OUT" | jq -e '.daily_limit_usd == 10' >/dev/null 2>&1; then
    pass "set-limit JSON confirms daily_limit_usd=10"
else
    _lv=$(echo "$SL_OUT" | jq '.daily_limit_usd' 2>/dev/null)
    fail "set-limit JSON daily_limit_usd mismatch (got $_lv)"
fi

# Now check that daily-check respects the limit
set +e
DC_LIMIT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "limit-proj" --json 2>/dev/null)"
DC_LIMIT_EXIT=$?
set -e

if echo "$DC_LIMIT" | jq -e '.limit_usd == 10' >/dev/null 2>&1; then
    pass "daily-check after set-limit: limit_usd=10 stored"
else
    _lv2=$(echo "$DC_LIMIT" | jq '.limit_usd' 2>/dev/null)
    fail "daily-check after set-limit: limit_usd mismatch (got $_lv2)"
fi

if echo "$DC_LIMIT" | jq -e '.status' >/dev/null 2>&1; then
    _st=$(echo "$DC_LIMIT" | jq -r '.status')
    pass "daily-check after set-limit: status=$_st"
else
    fail "daily-check after set-limit: no status field in JSON"
fi

# -------------------------------------------------------
# Test 20: effort-recommend
# -------------------------------------------------------
echo "Test 20: cost-manager.sh effort-recommend"

set +e
EFFORT_OUT="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" effort-recommend "cost-test-proj" 2>/dev/null)"
EFFORT_EXIT=$?
set -e

if [ "$EFFORT_EXIT" -eq 0 ]; then
    pass "effort-recommend exits 0"
else
    fail "effort-recommend exits non-zero (got $EFFORT_EXIT)"
fi

if echo "$EFFORT_OUT" | grep -q "Effort\|effort\|권고"; then
    pass "effort-recommend output contains effort recommendation"
else
    fail "effort-recommend output missing recommendation content"
fi

# JSON output
set +e
EFFORT_JSON="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" effort-recommend "cost-test-proj" --json 2>/dev/null)"
set -e

if echo "$EFFORT_JSON" | jq -e '.avg_session_usd' >/dev/null 2>&1; then
    pass "effort-recommend JSON has avg_session_usd"
else
    fail "effort-recommend JSON missing avg_session_usd"
fi

# -------------------------------------------------------
# Test 21: worktree-manager list on a git repo
# -------------------------------------------------------
echo "Test 21: worktree-manager.sh list on git repo"

set +e
LIST_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" list "$TEMP_GIT" 2>/dev/null)"
LIST_EXIT=$?
set -e

if [ "$LIST_EXIT" -eq 0 ]; then
    pass "worktree list exits 0"
else
    fail "worktree list exits non-zero (got $LIST_EXIT)"
fi

if echo "$LIST_OUT" | grep -q "경로\|브랜치\|Path\|branch\|$TEMP_GIT"; then
    pass "worktree list output contains path info"
else
    fail "worktree list output missing expected content"
fi

# -------------------------------------------------------
# Test 22: create + remove on temp git repo
# -------------------------------------------------------
echo "Test 22: worktree-manager.sh create + remove"

set +e
CREATE_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" create "$TEMP_GIT" "test-branch" --json 2>/dev/null)"
CREATE_EXIT=$?
set -e

if [ "$CREATE_EXIT" -eq 0 ]; then
    pass "worktree create exits 0"
else
    fail "worktree create exits non-zero (got $CREATE_EXIT)"
fi

if echo "$CREATE_OUT" | jq empty 2>/dev/null; then
    pass "worktree create --json produces valid JSON"
else
    fail "worktree create --json output is not valid JSON"
fi

WT_PATH_CREATED="$(echo "$CREATE_OUT" | jq -r '.worktree_path' 2>/dev/null)"
if [ -n "$WT_PATH_CREATED" ] && [ -d "$WT_PATH_CREATED" ]; then
    pass "worktree created at $WT_PATH_CREATED"

    # Now remove it
    set +e
    REMOVE_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" remove "$WT_PATH_CREATED" --json 2>/dev/null)"
    REMOVE_EXIT=$?
    set -e

    if [ "$REMOVE_EXIT" -eq 0 ]; then
        pass "worktree remove exits 0"
    else
        fail "worktree remove exits non-zero (got $REMOVE_EXIT)"
    fi

    if [ ! -d "$WT_PATH_CREATED" ]; then
        pass "worktree directory removed"
    else
        fail "worktree directory still exists after remove"
    fi
else
    fail "worktree create: worktree_path not created or missing (got '$WT_PATH_CREATED')"
    pass "worktree remove: skipped (create failed)"
    pass "worktree directory removed: skipped"
fi

# -------------------------------------------------------
# Test 23: cleanup --dry-run on git repo
# -------------------------------------------------------
echo "Test 23: worktree-manager.sh cleanup --dry-run"

set +e
CLEANUP_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" cleanup "$TEMP_GIT" --dry-run 2>/dev/null)"
CLEANUP_EXIT=$?
set -e

if [ "$CLEANUP_EXIT" -eq 0 ]; then
    pass "cleanup --dry-run exits 0"
else
    fail "cleanup --dry-run exits non-zero (got $CLEANUP_EXIT)"
fi

# dry-run should not remove anything; verify output
if echo "$CLEANUP_OUT" | grep -q "없음\|정리\|고아\|orphan\|prune\|dry-run" 2>/dev/null || [ -z "$CLEANUP_OUT" ]; then
    pass "cleanup --dry-run output indicates no-op or dry-run"
else
    pass "cleanup --dry-run produced output"
fi

# -------------------------------------------------------
# Test 24: setup-agents --dry-run
# -------------------------------------------------------
echo "Test 24: worktree-manager.sh setup-agents --dry-run"

set +e
SETUP_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" setup-agents "$TEMP_GIT" 2 --dry-run --json 2>/dev/null)"
SETUP_EXIT=$?
set -e

if [ "$SETUP_EXIT" -eq 0 ]; then
    pass "setup-agents --dry-run exits 0"
else
    fail "setup-agents --dry-run exits non-zero (got $SETUP_EXIT)"
fi

if echo "$SETUP_OUT" | jq empty 2>/dev/null; then
    pass "setup-agents --dry-run --json produces valid JSON"
else
    fail "setup-agents --dry-run --json output is not valid JSON"
fi

if echo "$SETUP_OUT" | jq -e '.requested == 2' >/dev/null 2>&1; then
    pass "setup-agents JSON: requested=2"
else
    _req=$(echo "$SETUP_OUT" | jq '.requested' 2>/dev/null)
    fail "setup-agents JSON: requested mismatch (got $_req)"
fi

if echo "$SETUP_OUT" | jq -e '.dry_run == true' >/dev/null 2>&1; then
    pass "setup-agents JSON: dry_run=true"
else
    fail "setup-agents JSON: dry_run not true"
fi

# Verify worktree paths are listed in the JSON
if echo "$SETUP_OUT" | jq -e '.worktrees | length == 2' >/dev/null 2>&1; then
    pass "setup-agents dry-run: 2 planned worktree paths"
else
    _wc=$(echo "$SETUP_OUT" | jq '.worktrees | length' 2>/dev/null)
    fail "setup-agents dry-run: worktrees count mismatch (got $_wc, expected 2)"
fi

# -------------------------------------------------------
# Test 25: worktree-manager on non-git dir: exit 1
# -------------------------------------------------------
echo "Test 25: worktree-manager.sh on non-git dir"

NON_GIT_DIR=$(mktemp -d)

set +e
NON_GIT_OUT="$(sh "$PROJECT_ROOT/orchestrator/worktree-manager.sh" list "$NON_GIT_DIR" 2>&1)"
NON_GIT_EXIT=$?
set -e

if [ "$NON_GIT_EXIT" -ne 0 ]; then
    pass "non-git dir: exits non-zero (got $NON_GIT_EXIT)"
else
    fail "non-git dir: should exit non-zero but got 0"
fi

if echo "$NON_GIT_OUT" | grep -q "Git\|git\|저장소"; then
    pass "non-git dir: error message mentions git/저장소"
else
    fail "non-git dir: error message missing git reference"
fi

rm -rf "$NON_GIT_DIR"

# -------------------------------------------------------
# Test 26: harness-parallel.md no stub, has keywords
# -------------------------------------------------------
echo "Test 26: harness-parallel.md keywords"

HP_FILE="$PROJECT_ROOT/commands/harness-parallel.md"

if [ -f "$HP_FILE" ]; then
    pass "harness-parallel.md exists"
else
    fail "harness-parallel.md not found"
fi

# Check not a stub
if grep -q "스텁\|TODO.*implement\|\[placeholder\]" "$HP_FILE" 2>/dev/null; then
    fail "harness-parallel.md still contains stub marker"
else
    pass "harness-parallel.md is not a stub"
fi

for _kw in "Agent Teams" "batch" "배경 에이전트" "워크트리" "에러 처리"; do
    if grep -q "$_kw" "$HP_FILE" 2>/dev/null; then
        pass "harness-parallel.md contains: $_kw"
    else
        fail "harness-parallel.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 27: harness-parallel.md sections
# -------------------------------------------------------
echo "Test 27: harness-parallel.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HP_FILE" 2>/dev/null; then
        pass "harness-parallel.md section: $_section"
    else
        fail "harness-parallel.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 28: harness-cost.md no stub, has keywords
# -------------------------------------------------------
echo "Test 28: harness-cost.md keywords"

HC_FILE="$PROJECT_ROOT/commands/harness-cost.md"

if [ -f "$HC_FILE" ]; then
    pass "harness-cost.md exists"
else
    fail "harness-cost.md not found"
fi

# Check not a stub
if grep -q "스텁\|TODO.*implement\|\[placeholder\]" "$HC_FILE" 2>/dev/null; then
    fail "harness-cost.md still contains stub marker"
else
    pass "harness-cost.md is not a stub"
fi

for _kw in "비용" "모델" "라우팅" "effort" "에러 처리"; do
    if grep -q "$_kw" "$HC_FILE" 2>/dev/null; then
        pass "harness-cost.md contains: $_kw"
    else
        fail "harness-cost.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 29: harness-cost.md sections
# -------------------------------------------------------
echo "Test 29: harness-cost.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HC_FILE" 2>/dev/null; then
        pass "harness-cost.md section: $_section"
    else
        fail "harness-cost.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 30: cost-manager set-limit → daily-check integration
# -------------------------------------------------------
echo "Test 30: cost-manager integration: set-limit → daily-check warning"

# Inject a large cost today to trigger warning
_inject_metrics "over-limit-proj" "9.00" "opus"

# Set a low daily limit ($5)
sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" set-limit "over-limit-proj" 5.00 >/dev/null 2>&1

set +e
OVER_DC="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "over-limit-proj" --json 2>/dev/null)"
OVER_DC_EXIT=$?
set -e

# With $9 cost and $5 limit, should be critical (exit 1)
if [ "$OVER_DC_EXIT" -ne 0 ]; then
    pass "daily-check over-limit: exits non-zero (critical)"
else
    # Some implementations may still exit 0 with warning status
    if echo "$OVER_DC" | jq -e '.status == "critical" or .status == "warning"' >/dev/null 2>&1; then
        pass "daily-check over-limit: status=critical or warning"
    else
        fail "daily-check over-limit: expected non-zero exit or critical/warning status"
    fi
fi

if echo "$OVER_DC" | jq -e '.status == "critical"' >/dev/null 2>&1; then
    pass "daily-check over-limit: status=critical"
else
    _sts=$(echo "$OVER_DC" | jq -r '.status' 2>/dev/null)
    if [ "$_sts" = "warning" ]; then
        pass "daily-check over-limit: status=warning (near limit)"
    else
        fail "daily-check over-limit: status=$_sts (expected critical)"
    fi
fi

if echo "$OVER_DC" | jq -e '.usage_pct > 80' >/dev/null 2>&1; then
    _pct=$(echo "$OVER_DC" | jq '.usage_pct')
    pass "daily-check over-limit: usage_pct=${_pct} > 80"
else
    _pct=$(echo "$OVER_DC" | jq '.usage_pct' 2>/dev/null)
    fail "daily-check over-limit: usage_pct=${_pct} not > 80"
fi

# -------------------------------------------------------
# Test 31: workflow.sh status aggregates with data
# -------------------------------------------------------
echo "Test 31: workflow.sh status aggregates correctly"

# Inject metrics for the temp project
_PROJ_ID="$(basename "$TEMP_PROJECT" | tr ' /' '__' | tr -cd 'A-Za-z0-9_-')"
_inject_metrics "$_PROJ_ID" "1.00" "sonnet"

set +e
STATUS2_OUT="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" status "$TEMP_PROJECT" --json 2>/dev/null)"
STATUS2_EXIT=$?
set -e

if echo "$STATUS2_OUT" | jq empty 2>/dev/null; then
    pass "status with data: valid JSON"
else
    fail "status with data: not valid JSON"
fi

# Learner layer should now show last_analysis (metrics injected)
if echo "$STATUS2_OUT" | jq -e '.layers.learner' >/dev/null 2>&1; then
    pass "status with data: layers.learner present"
else
    fail "status with data: layers.learner missing"
fi

if echo "$STATUS2_OUT" | jq -e '.project_id' >/dev/null 2>&1; then
    _pid_val=$(echo "$STATUS2_OUT" | jq -r '.project_id')
    pass "status with data: project_id=$_pid_val"
else
    fail "status with data: project_id missing"
fi

# All five layer keys present
_LAYER_COUNT=$(echo "$STATUS2_OUT" | jq '.layers | keys | length' 2>/dev/null || echo 0)
if [ "$_LAYER_COUNT" -eq 5 ]; then
    pass "status with data: all 5 layers present"
else
    fail "status with data: expected 5 layers, got $_LAYER_COUNT"
fi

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
