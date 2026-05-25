#!/bin/sh
# test-automation.sh — Phase 10 smoke tests for automation/
# Usage: sh tests/test-automation.sh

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

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# Temp project with valid settings.local.json
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude"

cat > "$TEMP_PROJECT/.claude/settings.local.json" << 'EOF'
{
  "autoMode": {
    "environment": "소프트웨어 개발 환경",
    "allow": ["git status", "npm test"],
    "soft_deny": ["git push --force"]
  }
}
EOF

# Inject blocked_patterns metrics for a given project_id
_inject_auto_mode_metrics() {
    _pid="$1"
    _dir="$HARNESS_REGISTRY_DIR/metrics/$_pid"
    mkdir -p "$_dir"
    _today=$(date -u +"%Y-%m-%d")
    printf '{"timestamp":"2026-04-04T10:00:00Z","project_id":"%s","auto_mode":{"enabled":true,"permissions_auto_approved":50,"permissions_blocked":5,"blocked_patterns":["git push --force","rm -rf /","curl | bash"]}}\n' "$_pid" >> "$_dir/$_today.jsonl"
    printf '{"timestamp":"2026-04-04T11:00:00Z","project_id":"%s","auto_mode":{"enabled":true,"permissions_auto_approved":40,"permissions_blocked":3,"blocked_patterns":["git push --force","npm publish"]}}\n' "$_pid" >> "$_dir/$_today.jsonl"
}

trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR"' EXIT

# -------------------------------------------------------
# Test 1: auto-mode-generator.py syntax
# -------------------------------------------------------
echo "Test 1: auto-mode-generator.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/automation/auto-mode-generator.py" 2>/dev/null; then
    pass "auto-mode-generator.py syntax OK"
else
    fail "auto-mode-generator.py syntax error"
fi

# -------------------------------------------------------
# Test 2: auto-mode-validator.sh syntax
# -------------------------------------------------------
echo "Test 2: auto-mode-validator.sh syntax"

if sh -n "$PROJECT_ROOT/automation/auto-mode-validator.sh" 2>/dev/null; then
    pass "auto-mode-validator.sh syntax OK"
else
    fail "auto-mode-validator.sh syntax error"
fi

# -------------------------------------------------------
# Test 3: schedule-generator.py syntax
# -------------------------------------------------------
echo "Test 3: schedule-generator.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/automation/schedule-generator.py" 2>/dev/null; then
    pass "schedule-generator.py syntax OK"
else
    fail "schedule-generator.py syntax error"
fi

# -------------------------------------------------------
# Test 4: permission-denied-analyzer.py syntax
# -------------------------------------------------------
echo "Test 4: permission-denied-analyzer.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/automation/permission-denied-analyzer.py" 2>/dev/null; then
    pass "permission-denied-analyzer.py syntax OK"
else
    fail "permission-denied-analyzer.py syntax error"
fi

# -------------------------------------------------------
# Test 5: plan-capability-checker.py syntax
# -------------------------------------------------------
echo "Test 5: plan-capability-checker.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/automation/plan-capability-checker.py" 2>/dev/null; then
    pass "plan-capability-checker.py syntax OK"
else
    fail "plan-capability-checker.py syntax error"
fi

# -------------------------------------------------------
# Test 6: auto-mode-generator.py --project-type api-backend --json
# -------------------------------------------------------
echo "Test 6: auto-mode-generator.py api-backend --json structure"

GEN_OUT="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend --json --dry-run 2>/dev/null)"

if echo "$GEN_OUT" | jq empty 2>/dev/null; then
    pass "api-backend: produces valid JSON"
else
    fail "api-backend: output is not valid JSON"
fi

if echo "$GEN_OUT" | jq -e '.config.autoMode.environment' >/dev/null 2>&1; then
    pass "api-backend: has autoMode.environment"
else
    fail "api-backend: missing autoMode.environment"
fi

if echo "$GEN_OUT" | jq -e '.config.autoMode.allow | length > 0' >/dev/null 2>&1; then
    pass "api-backend: has autoMode.allow (non-empty)"
else
    fail "api-backend: autoMode.allow missing or empty"
fi

if echo "$GEN_OUT" | jq -e '.config.autoMode.soft_deny | length > 0' >/dev/null 2>&1; then
    pass "api-backend: has autoMode.soft_deny (non-empty)"
else
    fail "api-backend: autoMode.soft_deny missing or empty"
fi

# -------------------------------------------------------
# Test 7: auto-mode-generator.py web-frontend has npm-specific entries
# -------------------------------------------------------
echo "Test 7: auto-mode-generator.py web-frontend npm entries"

WF_OUT="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type web-frontend --json --dry-run 2>/dev/null)"

if echo "$WF_OUT" | jq empty 2>/dev/null; then
    pass "web-frontend: produces valid JSON"
else
    fail "web-frontend: output is not valid JSON"
fi

WF_ENV="$(echo "$WF_OUT" | jq -r '.config.autoMode.environment' 2>/dev/null)"
if [ "$WF_ENV" != "$( echo "$GEN_OUT" | jq -r '.config.autoMode.environment' 2>/dev/null )" ]; then
    pass "web-frontend: different environment preset from api-backend"
else
    fail "web-frontend: same environment as api-backend (presets not differentiated)"
fi

# Check for npm-specific entry in allow
if echo "$WF_OUT" | jq -r '.config.autoMode.allow[]' 2>/dev/null | grep -q "npm"; then
    pass "web-frontend: allow list contains npm entry"
else
    fail "web-frontend: allow list missing npm entry"
fi

# -------------------------------------------------------
# Test 8: All 6 project types produce valid JSON
# -------------------------------------------------------
echo "Test 8: all 6 project types produce valid JSON"

for _type in api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent; do
    _out="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
        --project-type "$_type" --json --dry-run 2>/dev/null)"
    if echo "$_out" | jq empty 2>/dev/null; then
        pass "project-type=$_type: valid JSON"
    else
        fail "project-type=$_type: invalid JSON"
    fi
done

# -------------------------------------------------------
# Test 9: auto-mode-generator.py --profile flag
# -------------------------------------------------------
echo "Test 9: auto-mode-generator.py --profile flag"

PROFILE_TMP="$(mktemp).json"
printf '{"project_type":"ml-service","name":"test-ml"}\n' > "$PROFILE_TMP"

PROF_OUT="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --profile "$PROFILE_TMP" --json --dry-run 2>/dev/null)"
rm -f "$PROFILE_TMP"

if echo "$PROF_OUT" | jq empty 2>/dev/null; then
    pass "--profile: produces valid JSON"
else
    fail "--profile: output is not valid JSON"
fi

if echo "$PROF_OUT" | jq -e '.project_type == "ml-service"' >/dev/null 2>&1; then
    pass "--profile: project_type=ml-service extracted from profile"
else
    _pt="$(echo "$PROF_OUT" | jq -r '.project_type' 2>/dev/null)"
    fail "--profile: project_type=$_pt (expected ml-service)"
fi

# -------------------------------------------------------
# Test 10: auto-mode-validator.sh validate with valid settings
# -------------------------------------------------------
echo "Test 10: auto-mode-validator.sh validate valid project"

VAL_OUT="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" \
    validate "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$VAL_OUT" | jq empty 2>/dev/null; then
    pass "validator: produces valid JSON"
else
    fail "validator: output is not valid JSON"
fi

VAL_STATUS="$(echo "$VAL_OUT" | jq -r '.status' 2>/dev/null)"
if [ "$VAL_STATUS" = "pass" ] || [ "$VAL_STATUS" = "warn" ]; then
    pass "validator: valid project → status=$VAL_STATUS (pass or warn)"
else
    fail "validator: valid project → unexpected status=$VAL_STATUS"
fi

if echo "$VAL_OUT" | jq -e '.summary.total >= 1' >/dev/null 2>&1; then
    pass "validator: summary.total >= 1 checks run"
else
    fail "validator: summary.total missing or 0"
fi

# -------------------------------------------------------
# Test 11: auto-mode-validator.sh validate without settings.local.json
# -------------------------------------------------------
echo "Test 11: auto-mode-validator.sh validate missing settings"

NO_SETTINGS_DIR="$(mktemp -d)"
mkdir -p "$NO_SETTINGS_DIR/.claude"

VAL_MISS="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" \
    validate "$NO_SETTINGS_DIR" --json 2>/dev/null)"
rm -rf "$NO_SETTINGS_DIR"

if echo "$VAL_MISS" | jq empty 2>/dev/null; then
    pass "validator missing: produces valid JSON"
else
    fail "validator missing: output is not valid JSON"
fi

MISS_STATUS="$(echo "$VAL_MISS" | jq -r '.status' 2>/dev/null)"
if [ "$MISS_STATUS" = "warn" ] || [ "$MISS_STATUS" = "fail" ]; then
    pass "validator missing: no settings → status=$MISS_STATUS (warn or fail)"
else
    fail "validator missing: no settings → unexpected status=$MISS_STATUS"
fi

# -------------------------------------------------------
# Test 12: auto-mode-validator.sh compare subcommand
# -------------------------------------------------------
echo "Test 12: auto-mode-validator.sh compare subcommand"

# compare exits 0 (even without settings), we check it doesn't crash
if sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" \
    compare "$TEMP_PROJECT" --json >/dev/null 2>&1; then
    pass "compare: runs without error"
else
    _exit=$?
    fail "compare: exited with error code $_exit"
fi

CMP_OUT="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" \
    compare "$TEMP_PROJECT" --json 2>/dev/null)"

if echo "$CMP_OUT" | jq empty 2>/dev/null; then
    pass "compare: produces valid JSON"
else
    fail "compare: output is not valid JSON"
fi

if echo "$CMP_OUT" | jq -e '.subcommand == "compare"' >/dev/null 2>&1; then
    pass "compare: subcommand=compare in output"
else
    fail "compare: subcommand field mismatch"
fi

# -------------------------------------------------------
# Test 13: permission-denied-analyzer.py empty project → 0 patterns
# -------------------------------------------------------
echo "Test 13: permission-denied-analyzer.py empty project"

PDA_EMPTY="$(python3 "$PROJECT_ROOT/automation/permission-denied-analyzer.py" \
    "nonexistent-pda-project" --json 2>/dev/null)"

if echo "$PDA_EMPTY" | jq empty 2>/dev/null; then
    pass "pda empty: produces valid JSON"
else
    fail "pda empty: output is not valid JSON"
fi

if echo "$PDA_EMPTY" | jq -e '.total_sessions == 0' >/dev/null 2>&1; then
    pass "pda empty: total_sessions=0"
else
    _ts="$(echo "$PDA_EMPTY" | jq '.total_sessions' 2>/dev/null)"
    fail "pda empty: total_sessions=$_ts (expected 0)"
fi

if echo "$PDA_EMPTY" | jq -e '.top_blocked | length == 0' >/dev/null 2>&1; then
    pass "pda empty: top_blocked is empty"
else
    fail "pda empty: top_blocked not empty for nonexistent project"
fi

# -------------------------------------------------------
# Test 14: permission-denied-analyzer.py with injected metrics
# -------------------------------------------------------
echo "Test 14: permission-denied-analyzer.py with blocked_patterns metrics"

_inject_auto_mode_metrics "pda-test-project"

PDA_OUT="$(python3 "$PROJECT_ROOT/automation/permission-denied-analyzer.py" \
    "pda-test-project" --json 2>/dev/null)"

if echo "$PDA_OUT" | jq empty 2>/dev/null; then
    pass "pda injected: produces valid JSON"
else
    fail "pda injected: output is not valid JSON"
fi

if echo "$PDA_OUT" | jq -e '.top_blocked | length > 0' >/dev/null 2>&1; then
    _cnt="$(echo "$PDA_OUT" | jq '.top_blocked | length' 2>/dev/null)"
    pass "pda injected: top_blocked has $_cnt entries (> 0)"
else
    fail "pda injected: top_blocked is empty despite injected metrics"
fi

# git push --force appears in both entries → should be top pattern
TOP_CMD="$(echo "$PDA_OUT" | jq -r '.top_blocked[0].command' 2>/dev/null)"
if [ "$TOP_CMD" = "git push --force" ]; then
    pass "pda injected: top pattern is 'git push --force'"
else
    fail "pda injected: top pattern='$TOP_CMD' (expected 'git push --force')"
fi

TOP_COUNT="$(echo "$PDA_OUT" | jq '.top_blocked[0].count' 2>/dev/null)"
if [ "$TOP_COUNT" -ge 2 ] 2>/dev/null; then
    pass "pda injected: top pattern count=$TOP_COUNT (>= 2)"
else
    fail "pda injected: top pattern count=$TOP_COUNT (expected >= 2)"
fi

# -------------------------------------------------------
# Test 15: permission-denied-analyzer.py --suggest flag
# -------------------------------------------------------
echo "Test 15: permission-denied-analyzer.py --suggest flag"

PDA_SUGG="$(python3 "$PROJECT_ROOT/automation/permission-denied-analyzer.py" \
    "pda-test-project" --json --suggest 2>/dev/null)"

if echo "$PDA_SUGG" | jq empty 2>/dev/null; then
    pass "pda suggest: produces valid JSON"
else
    fail "pda suggest: output is not valid JSON"
fi

if echo "$PDA_SUGG" | jq -e '.suggestions != null' >/dev/null 2>&1; then
    pass "pda suggest: suggestions field present"
else
    fail "pda suggest: suggestions field missing"
fi

if echo "$PDA_SUGG" | jq -e '.suggestions | has("move_to_soft_deny")' >/dev/null 2>&1; then
    pass "pda suggest: suggestions.move_to_soft_deny present"
else
    fail "pda suggest: suggestions.move_to_soft_deny missing"
fi

# -------------------------------------------------------
# Test 16: schedule-generator.py --project-type api-backend --json
# (Use temp file: scheduling_decision_tree contains embedded newlines
#  which cause echo "$var" | jq to fail with U+000A parse error)
# -------------------------------------------------------
echo "Test 16: schedule-generator.py api-backend --json structure"

SG_TMP="$(mktemp)"
python3 "$PROJECT_ROOT/automation/schedule-generator.py" \
    --project-type api-backend --json >"$SG_TMP" 2>/dev/null

if jq empty "$SG_TMP" 2>/dev/null; then
    pass "schedule-gen api-backend: produces valid JSON"
else
    fail "schedule-gen api-backend: output is not valid JSON"
fi

if jq -e '.presets | length > 0' "$SG_TMP" >/dev/null 2>&1; then
    pass "schedule-gen api-backend: has presets array (non-empty)"
else
    fail "schedule-gen api-backend: presets missing or empty"
fi

if jq -e '.desktop_tasks | length > 0' "$SG_TMP" >/dev/null 2>&1; then
    pass "schedule-gen api-backend: has desktop_tasks (non-empty)"
else
    fail "schedule-gen api-backend: desktop_tasks missing or empty"
fi

if jq -e '.project_type == "api-backend"' "$SG_TMP" >/dev/null 2>&1; then
    pass "schedule-gen api-backend: project_type=api-backend"
else
    fail "schedule-gen api-backend: project_type mismatch"
fi

# -------------------------------------------------------
# Test 17: schedule-generator.py --type loop
# -------------------------------------------------------
echo "Test 17: schedule-generator.py --type loop filter"

SG_LOOP_TMP="$(mktemp)"
python3 "$PROJECT_ROOT/automation/schedule-generator.py" \
    --project-type api-backend --json --type loop >"$SG_LOOP_TMP" 2>/dev/null

if jq empty "$SG_LOOP_TMP" 2>/dev/null; then
    pass "schedule-gen loop: produces valid JSON"
else
    fail "schedule-gen loop: output is not valid JSON"
fi

if jq -e '.presets | length > 0' "$SG_LOOP_TMP" >/dev/null 2>&1; then
    pass "schedule-gen loop: presets present"
else
    fail "schedule-gen loop: presets missing"
fi

if jq -e '.desktop_tasks | length == 0' "$SG_LOOP_TMP" >/dev/null 2>&1; then
    pass "schedule-gen loop: desktop_tasks filtered out"
else
    _dt="$(jq '.desktop_tasks | length' "$SG_LOOP_TMP" 2>/dev/null)"
    fail "schedule-gen loop: desktop_tasks=$_dt (expected 0 when --type loop)"
fi

# -------------------------------------------------------
# Test 18: schedule-generator.py has cost estimation
# -------------------------------------------------------
echo "Test 18: schedule-generator.py estimated_daily_cost_usd"

COST_VAL="$(jq -r '.presets[0].estimated_daily_cost_usd' "$SG_TMP" 2>/dev/null)"
rm -f "$SG_TMP" "$SG_LOOP_TMP"

if echo "$COST_VAL" | grep -qE '^[0-9]+(\.[0-9]+)?$'; then
    pass "schedule-gen: estimated_daily_cost_usd=$COST_VAL (numeric)"
else
    fail "schedule-gen: estimated_daily_cost_usd='$COST_VAL' (not a number)"
fi

# Cost should be > 0 for api-backend (10min interval, 5000 tokens/run)
if python3 -c "import sys; v=float('$COST_VAL'); sys.exit(0 if v > 0 else 1)" 2>/dev/null; then
    pass "schedule-gen: estimated_daily_cost_usd > 0"
else
    fail "schedule-gen: estimated_daily_cost_usd=0 (expected > 0)"
fi

# -------------------------------------------------------
# Test 19: plan-capability-checker.py --plan team --json
# -------------------------------------------------------
echo "Test 19: plan-capability-checker.py --plan team all features"

PCC_TEAM="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan team --json 2>/dev/null)"

if echo "$PCC_TEAM" | jq empty 2>/dev/null; then
    pass "pcc team: produces valid JSON"
else
    fail "pcc team: output is not valid JSON"
fi

if echo "$PCC_TEAM" | jq -e '.plan == "team"' >/dev/null 2>&1; then
    pass "pcc team: plan=team"
else
    fail "pcc team: plan field mismatch"
fi

TEAM_AVAIL="$(echo "$PCC_TEAM" | jq '.available_count' 2>/dev/null)"
if [ "$TEAM_AVAIL" -ge 9 ] 2>/dev/null; then
    pass "pcc team: available_count=$TEAM_AVAIL (>= 9, all features)"
else
    fail "pcc team: available_count=$TEAM_AVAIL (expected >= 9)"
fi

# Verify auto_mode is available for team
if echo "$PCC_TEAM" | jq -e '.features.auto_mode.available == true' >/dev/null 2>&1; then
    pass "pcc team: auto_mode available"
else
    fail "pcc team: auto_mode not available"
fi

# -------------------------------------------------------
# Test 20: plan-capability-checker.py --plan free
# -------------------------------------------------------
echo "Test 20: plan-capability-checker.py --plan free limited features"

PCC_FREE="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan free --json 2>/dev/null)"

if echo "$PCC_FREE" | jq empty 2>/dev/null; then
    pass "pcc free: produces valid JSON"
else
    fail "pcc free: output is not valid JSON"
fi

FREE_AVAIL="$(echo "$PCC_FREE" | jq '.available_count' 2>/dev/null)"
if [ "$FREE_AVAIL" -le 3 ] 2>/dev/null; then
    pass "pcc free: available_count=$FREE_AVAIL (<= 3, limited features)"
else
    fail "pcc free: available_count=$FREE_AVAIL (expected <= 3)"
fi

# cloud_scheduled_tasks and cloud_auto_fix should be available on free
if echo "$PCC_FREE" | jq -e '.features.cloud_scheduled_tasks.available == true' >/dev/null 2>&1; then
    pass "pcc free: cloud_scheduled_tasks available"
else
    fail "pcc free: cloud_scheduled_tasks not available (expected available)"
fi

if echo "$PCC_FREE" | jq -e '.features.cloud_auto_fix.available == true' >/dev/null 2>&1; then
    pass "pcc free: cloud_auto_fix available"
else
    fail "pcc free: cloud_auto_fix not available (expected available)"
fi

# auto_mode should NOT be available on free
if echo "$PCC_FREE" | jq -e '.features.auto_mode.available == false' >/dev/null 2>&1; then
    pass "pcc free: auto_mode not available (correct)"
else
    fail "pcc free: auto_mode unexpectedly available"
fi

# -------------------------------------------------------
# Test 21: plan-capability-checker.py --check auto-mode --plan pro
# -------------------------------------------------------
echo "Test 21: plan-capability-checker.py --check auto-mode --plan pro"

PCC_CHECK="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --check auto-mode --plan pro --json 2>/dev/null)"

if echo "$PCC_CHECK" | jq empty 2>/dev/null; then
    pass "pcc check auto-mode pro: produces valid JSON"
else
    fail "pcc check auto-mode pro: output is not valid JSON"
fi

if echo "$PCC_CHECK" | jq -e '.features.auto_mode.available == false' >/dev/null 2>&1; then
    pass "pcc check auto-mode pro: auto_mode unavailable on pro"
else
    fail "pcc check auto-mode pro: auto_mode availability mismatch"
fi

if echo "$PCC_CHECK" | jq -e '.total_features == 1' >/dev/null 2>&1; then
    pass "pcc check auto-mode: total_features=1 (only auto_mode checked)"
else
    _tf="$(echo "$PCC_CHECK" | jq '.total_features' 2>/dev/null)"
    fail "pcc check auto-mode: total_features=$_tf (expected 1)"
fi

# -------------------------------------------------------
# Test 22: plan-capability-checker.py --suggest --plan free
# -------------------------------------------------------
echo "Test 22: plan-capability-checker.py --suggest --plan free"

PCC_SUGG="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan free --json --suggest 2>/dev/null)"

if echo "$PCC_SUGG" | jq empty 2>/dev/null; then
    pass "pcc suggest free: produces valid JSON"
else
    fail "pcc suggest free: output is not valid JSON"
fi

SUGG_COUNT="$(echo "$PCC_SUGG" | jq '.suggestions | length' 2>/dev/null)"
if [ "$SUGG_COUNT" -ge 1 ] 2>/dev/null; then
    pass "pcc suggest free: $SUGG_COUNT suggestions (>= 1)"
else
    fail "pcc suggest free: $SUGG_COUNT suggestions (expected >= 1)"
fi

# auto_mode suggestion should have alternatives
if echo "$PCC_SUGG" | jq -e '[.suggestions[] | select(.feature == "auto_mode")] | length > 0' >/dev/null 2>&1; then
    pass "pcc suggest free: auto_mode suggestion present"
else
    fail "pcc suggest free: auto_mode suggestion missing"
fi

if echo "$PCC_SUGG" | jq -e '[.suggestions[] | select(.feature == "auto_mode")][0].alternatives | length > 0' >/dev/null 2>&1; then
    pass "pcc suggest free: auto_mode alternatives listed"
else
    fail "pcc suggest free: auto_mode alternatives empty"
fi

# -------------------------------------------------------
# Test 23: remote-advisor.md exists and has required content
# -------------------------------------------------------
echo "Test 23: remote-advisor.md content"

RA_FILE="$PROJECT_ROOT/automation/remote-advisor.md"

if [ -f "$RA_FILE" ]; then
    pass "remote-advisor.md exists"
else
    fail "remote-advisor.md not found"
fi

# Check YAML frontmatter
if head -1 "$RA_FILE" | grep -q "^---"; then
    pass "remote-advisor.md has frontmatter"
else
    fail "remote-advisor.md missing frontmatter"
fi

for _kw in "Remote Control" "\$CLAUDE_CODE_REMOTE" "타임아웃" "Auto Mode"; do
    if grep -q "$_kw" "$RA_FILE" 2>/dev/null; then
        pass "remote-advisor.md contains: $_kw"
    else
        fail "remote-advisor.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 24: harness-auto-mode.md no stub, has keywords
# -------------------------------------------------------
echo "Test 24: harness-auto-mode.md no stub, has keywords"

HAM_FILE="$PROJECT_ROOT/commands/harness-auto-mode.md"

if [ -f "$HAM_FILE" ]; then
    pass "harness-auto-mode.md exists"
else
    fail "harness-auto-mode.md not found"
fi

if grep -qi "스텁\|stub\|TODO: 구현 예정" "$HAM_FILE" 2>/dev/null; then
    fail "harness-auto-mode.md still contains stub marker"
else
    pass "harness-auto-mode.md no stub marker"
fi

for _kw in "Auto Mode" "settings.local" "환경" "allow" "soft_deny" "에러 처리"; do
    if grep -q "$_kw" "$HAM_FILE" 2>/dev/null; then
        pass "harness-auto-mode.md contains: $_kw"
    else
        fail "harness-auto-mode.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 25: harness-auto-mode.md sections
# -------------------------------------------------------
echo "Test 25: harness-auto-mode.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HAM_FILE" 2>/dev/null; then
        pass "harness-auto-mode.md section: $_section"
    else
        fail "harness-auto-mode.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 26: harness-schedule.md no stub, has keywords
# -------------------------------------------------------
echo "Test 26: harness-schedule.md no stub, has keywords"

HS_FILE="$PROJECT_ROOT/commands/harness-schedule.md"

if [ -f "$HS_FILE" ]; then
    pass "harness-schedule.md exists"
else
    fail "harness-schedule.md not found"
fi

if grep -qi "스텁\|stub\|TODO: 구현 예정" "$HS_FILE" 2>/dev/null; then
    fail "harness-schedule.md still contains stub marker"
else
    pass "harness-schedule.md no stub marker"
fi

for _kw in "/loop" "Desktop" "프리셋" "비용" "에러 처리"; do
    if grep -q "$_kw" "$HS_FILE" 2>/dev/null; then
        pass "harness-schedule.md contains: $_kw"
    else
        fail "harness-schedule.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 27: harness-schedule.md sections
# -------------------------------------------------------
echo "Test 27: harness-schedule.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HS_FILE" 2>/dev/null; then
        pass "harness-schedule.md section: $_section"
    else
        fail "harness-schedule.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 28: harness-remote.md no stub, has keywords
# -------------------------------------------------------
echo "Test 28: harness-remote.md no stub, has keywords"

HR_FILE="$PROJECT_ROOT/commands/harness-remote.md"

if [ -f "$HR_FILE" ]; then
    pass "harness-remote.md exists"
else
    fail "harness-remote.md not found"
fi

if grep -qi "스텁\|stub\|TODO: 구현 예정" "$HR_FILE" 2>/dev/null; then
    fail "harness-remote.md still contains stub marker"
else
    pass "harness-remote.md no stub marker"
fi

for _kw in "Remote Control" "CLAUDE_CODE_REMOTE" "타임아웃" "에러 처리"; do
    if grep -q "$_kw" "$HR_FILE" 2>/dev/null; then
        pass "harness-remote.md contains: $_kw"
    else
        fail "harness-remote.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 29: harness-remote.md sections
# -------------------------------------------------------
echo "Test 29: harness-remote.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HR_FILE" 2>/dev/null; then
        pass "harness-remote.md section: $_section"
    else
        fail "harness-remote.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 30: round-trip: auto-mode-generator → validator
# -------------------------------------------------------
echo "Test 30: integration round-trip generator → validator"

RT_DIR="$(mktemp -d)"
mkdir -p "$RT_DIR/.claude"

# Generate settings.local.json into temp dir (suppress text output)
python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend \
    --output "$RT_DIR/.claude/settings.local.json" >/dev/null 2>&1

if [ -f "$RT_DIR/.claude/settings.local.json" ]; then
    pass "round-trip: generator wrote settings.local.json"
else
    fail "round-trip: generator did not write settings.local.json"
fi

RT_VAL="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" \
    validate "$RT_DIR" --json 2>/dev/null)"

RT_STATUS="$(echo "$RT_VAL" | jq -r '.status' 2>/dev/null)"
if [ "$RT_STATUS" = "pass" ] || [ "$RT_STATUS" = "warn" ]; then
    pass "round-trip: validator status=$RT_STATUS (generated config is valid)"
else
    fail "round-trip: validator status=$RT_STATUS (expected pass or warn)"
fi

RT_FAIL="$(echo "$RT_VAL" | jq '.summary.fail' 2>/dev/null)"
if [ "$RT_FAIL" = "0" ]; then
    pass "round-trip: validator found 0 failures"
else
    fail "round-trip: validator found $RT_FAIL failures"
fi

rm -rf "$RT_DIR"

# -------------------------------------------------------
# Test 31: plan-checker team → auto-mode available → generator runs
# -------------------------------------------------------
echo "Test 31: integration plan-checker --plan team → generator"

INT_CHECK="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan team --check auto-mode --json 2>/dev/null)"

INT_AVAIL="$(echo "$INT_CHECK" | jq -r '.features.auto_mode.available' 2>/dev/null)"

if [ "$INT_AVAIL" = "true" ]; then
    pass "integration: plan=team → auto_mode available"

    # auto-mode available → generator should succeed
    INT_GEN="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
        --project-type api-backend --json --dry-run 2>/dev/null)"

    if echo "$INT_GEN" | jq -e '.validation == "ok"' >/dev/null 2>&1; then
        pass "integration: generator validation=ok after plan check"
    else
        _v="$(echo "$INT_GEN" | jq -r '.validation' 2>/dev/null)"
        fail "integration: generator validation=$_v (expected ok)"
    fi
else
    fail "integration: plan=team → auto_mode not available (got: $INT_AVAIL)"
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
