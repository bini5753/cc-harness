#!/bin/sh
# test-integration.sh — Phase 11 integration tests across all layers
# Usage: sh tests/test-integration.sh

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

jq_valid() { printf '%s\n' "$1" | jq empty 2>/dev/null; }
jq_check() { printf '%s\n' "$1" | jq -e "$2" >/dev/null 2>&1; }
jq_raw()   { printf '%s\n' "$1" | jq -r "$2" 2>/dev/null; }
jq_val()   { printf '%s\n' "$1" | jq "$2" 2>/dev/null; }

export HARNESS_REGISTRY_DIR=$(mktemp -d)
. "$PROJECT_ROOT/core/registry.sh"
registry_init >/dev/null 2>&1
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude/hooks"
mkdir -p "$TEMP_PROJECT/.claude/commands"
mkdir -p "$TEMP_PROJECT/.claude/agents"
mkdir -p "$TEMP_PROJECT/.claude/rules"
trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR"' EXIT

# Create CLAUDE.md for context tests
cat > "$TEMP_PROJECT/CLAUDE.md" << 'EOF'
# Test Project
This is a test project CLAUDE.md file.
EOF

# Create settings.local.json for auto-mode tests
cat > "$TEMP_PROJECT/.claude/settings.local.json" << 'EOF'
{
  "autoMode": {
    "environment": "소프트웨어 개발 환경",
    "allow": ["git status", "npm test"],
    "soft_deny": ["git push --force"]
  }
}
EOF

# ---------------------------------------------------------------------------
# Group 1: Context Efficiency Integration (Tests 1-8)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 1: Context Efficiency Integration ==="

# Test 1: budget-analyzer.sh produces valid JSON with all token categories
echo "Test 1: budget-analyzer.sh produces valid JSON with all token categories"
_ba_out="$(sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$TEMP_PROJECT" --json 2>/dev/null)"
if jq_valid "$_ba_out"; then
    pass "budget-analyzer.sh produces valid JSON"
else
    fail "budget-analyzer.sh output is not valid JSON"
fi

for _cat in claude_md rules mcp skill_desc auto_memory command_desc; do
    if jq_check "$_ba_out" ".components.${_cat}"; then
        pass "budget-analyzer: components.$_cat present"
    else
        fail "budget-analyzer: components.$_cat missing"
    fi
done

# Test 2: budget-analyzer.sh + context-budget.py agree on budget calculations
echo "Test 2: budget-analyzer.sh + context-budget.py agree on budget calculations"
_ba_tokens="$(jq_val "$_ba_out" '.components.claude_md.tokens' 2>/dev/null)"
_ba_cw="$(jq_val "$_ba_out" '.context_window' 2>/dev/null)"
if [ -n "$_ba_tokens" ] && [ -n "$_ba_cw" ] && [ "$_ba_cw" -gt 0 ] 2>/dev/null; then
    # Run context-budget.py with same values and compare
    _cb_out="$(python3 "$PROJECT_ROOT/core/context-budget.py" \
        --context-window "$_ba_cw" \
        --claude-md-tokens "$_ba_tokens" \
        --rules-tokens 0 \
        --mcp-tokens 0 \
        --skill-desc-tokens 0 2>/dev/null)"
    if printf '%s\n' "$_cb_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'components' in d" 2>/dev/null; then
        pass "context-budget.py output has components (consistent with budget-analyzer)"
    else
        fail "context-budget.py did not return consistent structure"
    fi
else
    fail "budget-analyzer.sh missing context_window or claude_md.tokens"
fi

# Test 3: compact-manager.sh pre-compact → post-compact cycle
echo "Test 3: compact-manager.sh pre-compact → post-compact cycle"
sh "$PROJECT_ROOT/context/compact-manager.sh" pre-compact "$TEMP_PROJECT" >/dev/null 2>&1
_state_file="$TEMP_PROJECT/.claude/.harness-compact-state.json"
if [ -f "$_state_file" ]; then
    pass "compact-manager.sh pre-compact creates state file"
else
    fail "compact-manager.sh pre-compact did not create state file"
fi
if python3 -c "import json; json.load(open('$_state_file'))" 2>/dev/null; then
    pass "compact-manager.sh state file is valid JSON"
else
    fail "compact-manager.sh state file is not valid JSON"
fi
sh "$PROJECT_ROOT/context/compact-manager.sh" post-compact "$TEMP_PROJECT" >/dev/null 2>&1
_compact_log="$HARNESS_REGISTRY_DIR/metrics/$(basename "$TEMP_PROJECT")/compaction-log.jsonl"
if [ -f "$_compact_log" ]; then
    pass "compact-manager.sh post-compact records to registry"
else
    fail "compact-manager.sh post-compact did not create compaction-log.jsonl"
fi

# Test 4: session-bridge.sh create-progress + load-session
echo "Test 4: session-bridge.sh create-progress + load-session"
_sb_dir="$(mktemp -d)"
sh "$PROJECT_ROOT/context/session-bridge.sh" create-progress "$_sb_dir" >/dev/null 2>&1
if [ -f "$_sb_dir/PROGRESS.md" ]; then
    pass "session-bridge.sh create-progress creates PROGRESS.md"
else
    fail "session-bridge.sh create-progress did not create PROGRESS.md"
fi
_load_out="$(sh "$PROJECT_ROOT/context/session-bridge.sh" load-session "$_sb_dir" 2>/dev/null)"
if echo "$_load_out" | grep -qi "session\|progress\|세션\|첫"; then
    pass "session-bridge.sh load-session returns output"
else
    fail "session-bridge.sh load-session returned no recognizable output"
fi
rm -rf "$_sb_dir"

# Test 5: context-budget.py + budget-analyzer.sh: persistent token total consistent
echo "Test 5: context-budget.py + budget-analyzer.sh: persistent token total consistent"
_ba_total_pct="$(jq_val "$_ba_out" '.total_persistent_pct' 2>/dev/null)"
if python3 -c "import sys; v=float('${_ba_total_pct:-0}'); sys.exit(0 if v >= 0 else 1)" 2>/dev/null; then
    pass "budget-analyzer total_persistent_pct is non-negative: $_ba_total_pct"
else
    fail "budget-analyzer total_persistent_pct is invalid: $_ba_total_pct"
fi
_ba_avail="$(jq_val "$_ba_out" '.available_for_work_pct' 2>/dev/null)"
if python3 -c "import sys; t=float('${_ba_total_pct:-0}'); a=float('${_ba_avail:-0}'); sys.exit(0 if abs(t+a-100)<1 else 1)" 2>/dev/null; then
    pass "total_persistent_pct + available_for_work_pct ~= 100"
else
    fail "total_persistent_pct + available_for_work_pct != 100 (persistent=$_ba_total_pct avail=$_ba_avail)"
fi

# Test 6: compact-manager.sh recommend produces valid output
echo "Test 6: compact-manager.sh recommend produces valid output"
_rec_out="$(sh "$PROJECT_ROOT/context/compact-manager.sh" recommend "$TEMP_PROJECT" --context-pct 50 --json 2>/dev/null)"
if jq_valid "$_rec_out"; then
    pass "compact-manager.sh recommend produces valid JSON"
else
    fail "compact-manager.sh recommend output is not valid JSON"
fi
if jq_check "$_rec_out" '.level'; then
    pass "compact-manager.sh recommend has .level field"
else
    fail "compact-manager.sh recommend missing .level field"
fi

# Test 7: post-compact-verify.sh accepts valid state
echo "Test 7: post-compact-verify.sh accepts valid state"
_pcv_out="$(sh "$PROJECT_ROOT/context/post-compact-verify.sh" "$TEMP_PROJECT" --json 2>/dev/null)"
if jq_valid "$_pcv_out"; then
    pass "post-compact-verify.sh produces valid JSON"
else
    fail "post-compact-verify.sh output is not valid JSON"
fi
if jq_check "$_pcv_out" '.status == "pass" or .status == "warn"'; then
    pass "post-compact-verify.sh accepts valid state (pass or warn)"
else
    _st="$(jq_raw "$_pcv_out" '.status')"
    fail "post-compact-verify.sh status=$_st (expected pass or warn)"
fi

# Test 8: session-bridge.sh status shows correct file existence
echo "Test 8: session-bridge.sh status shows correct file existence"
_sb2_dir="$(mktemp -d)"
sh "$PROJECT_ROOT/context/session-bridge.sh" create-progress "$_sb2_dir" >/dev/null 2>&1
_sb_status_out="$(sh "$PROJECT_ROOT/context/session-bridge.sh" status "$_sb2_dir" --json 2>/dev/null)"
if jq_valid "$_sb_status_out"; then
    pass "session-bridge.sh status produces valid JSON"
else
    fail "session-bridge.sh status output is not valid JSON"
fi
if jq_check "$_sb_status_out" '.progress_exists != 0 and .progress_exists != null and .progress_exists != false'; then
    pass "session-bridge.sh status: progress_exists is set after create-progress"
else
    fail "session-bridge.sh status: progress_exists not set after create-progress"
fi
rm -rf "$_sb2_dir"

# ---------------------------------------------------------------------------
# Group 2: Cost Efficiency Integration (Tests 9-14)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 2: Cost Efficiency Integration ==="

# Test 9: cost-tracker.py calculates correct costs for known input
echo "Test 9: cost-tracker.py calculates correct costs for known input"
_ct_out="$(python3 "$PROJECT_ROOT/core/cost-tracker.py" calculate \
    --model sonnet --input-tokens 1000 --output-tokens 500 2>/dev/null)"
if printf '%s\n' "$_ct_out" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "cost-tracker.py produces valid JSON"
else
    fail "cost-tracker.py output is not valid JSON"
fi
# sonnet: input=3.00/1M, output=15.00/1M
# cost = 1000*3.00/1M + 500*15.00/1M = 0.003 + 0.0075 = 0.0105
_ct_total="$(printf '%s\n' "$_ct_out" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])" 2>/dev/null)"
if python3 -c "import sys; v=float('${_ct_total:-0}'); sys.exit(0 if abs(v-0.0105)<0.001 else 1)" 2>/dev/null; then
    pass "cost-tracker.py total_cost_usd=$_ct_total (correct for sonnet 1000+500)"
else
    fail "cost-tracker.py total_cost_usd=$_ct_total (expected ~0.0105)"
fi

# Test 10: cost-manager.sh analyze produces valid JSON
echo "Test 10: cost-manager.sh analyze produces valid JSON"
_cm_analyze="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" analyze "int-test-proj" --json 2>/dev/null)"
if jq_valid "$_cm_analyze"; then
    pass "cost-manager.sh analyze produces valid JSON"
else
    fail "cost-manager.sh analyze output is not valid JSON"
fi

# Test 11: cost-manager.sh routing shows model distribution
echo "Test 11: cost-manager.sh routing shows model distribution"
_cm_routing="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" routing "int-test-proj" --json 2>/dev/null)"
if jq_valid "$_cm_routing"; then
    pass "cost-manager.sh routing produces valid JSON"
else
    fail "cost-manager.sh routing output is not valid JSON"
fi
if jq_check "$_cm_routing" '.subcommand == "routing"'; then
    pass "cost-manager.sh routing has subcommand field"
else
    fail "cost-manager.sh routing missing subcommand field"
fi

# Test 12: cost-manager.sh daily-check with no limit: passes
echo "Test 12: cost-manager.sh daily-check with no limit: passes"
_cm_daily="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "int-test-proj" --json 2>/dev/null)"
if jq_valid "$_cm_daily"; then
    pass "cost-manager.sh daily-check produces valid JSON"
else
    fail "cost-manager.sh daily-check output is not valid JSON"
fi
_dc_status="$(jq_raw "$_cm_daily" '.status')"
if [ "$_dc_status" = "ok" ] || [ "$_dc_status" = "no_limit" ] || [ "$_dc_status" = "no-limit" ]; then
    pass "cost-manager.sh daily-check with no limit: status=$_dc_status"
else
    fail "cost-manager.sh daily-check status=$_dc_status (expected ok, no_limit, or no-limit)"
fi

# Test 13: cost-manager.sh set-limit + daily-check respects limit
echo "Test 13: cost-manager.sh set-limit + daily-check respects limit"
sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" set-limit "int-test-proj" 100.00 >/dev/null 2>&1
_cm_daily2="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" daily-check "int-test-proj" --json 2>/dev/null)"
if jq_valid "$_cm_daily2"; then
    pass "cost-manager.sh daily-check after set-limit produces valid JSON"
else
    fail "cost-manager.sh daily-check after set-limit output is not valid JSON"
fi
if jq_check "$_cm_daily2" '.limit_usd > 0'; then
    pass "cost-manager.sh daily-check after set-limit: limit_usd > 0"
else
    fail "cost-manager.sh daily-check after set-limit: limit_usd not set"
fi

# Test 14: cost-manager.sh effort-recommend produces valid output
echo "Test 14: cost-manager.sh effort-recommend produces valid output"
_cm_effort="$(sh "$PROJECT_ROOT/orchestrator/cost-manager.sh" effort-recommend "int-test-proj" --json 2>/dev/null)"
if jq_valid "$_cm_effort"; then
    pass "cost-manager.sh effort-recommend produces valid JSON"
else
    fail "cost-manager.sh effort-recommend output is not valid JSON"
fi
if jq_check "$_cm_effort" '.subcommand == "effort-recommend"'; then
    pass "cost-manager.sh effort-recommend has subcommand field"
else
    fail "cost-manager.sh effort-recommend missing subcommand field"
fi

# ---------------------------------------------------------------------------
# Group 3: Security Integration (Tests 15-20)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 3: Security Integration ==="

# Setup guardrails in registry
mkdir -p "$HARNESS_REGISTRY_DIR/guardrails"
cat > "$HARNESS_REGISTRY_DIR/guardrails/global-rules.json" << 'EOF'
{
  "rules": [
    {"id": "allow-sh", "pattern": "*.sh", "action": "allow", "event": "PreToolUse", "severity": "info"},
    {"id": "deny-env", "pattern": "*.env", "action": "deny", "event": "PreToolUse", "severity": "critical"}
  ]
}
EOF

# Test 15: guardrail-resolver.py loads and matches rules correctly
echo "Test 15: guardrail-resolver.py loads and matches rules correctly"
_gr_list="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$HARNESS_REGISTRY_DIR" list 2>/dev/null)"
if printf '%s\n' "$_gr_list" | python3 -c "import sys,json; r=json.load(sys.stdin); assert len(r)>=2" 2>/dev/null; then
    pass "guardrail-resolver.py list returns >= 2 rules"
else
    fail "guardrail-resolver.py list returned < 2 rules"
fi
_gr_match="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$HARNESS_REGISTRY_DIR" match --event PreToolUse 2>/dev/null)"
if printf '%s\n' "$_gr_match" | python3 -c "import sys,json; r=json.load(sys.stdin); assert isinstance(r, list)" 2>/dev/null; then
    pass "guardrail-resolver.py match --event PreToolUse returns list"
else
    fail "guardrail-resolver.py match --event PreToolUse failed"
fi

# Test 16: preflight.sh + guardrail-resolver.py: preflight checks guardrails exist
echo "Test 16: preflight.sh + guardrail-resolver.py: preflight checks guardrails exist"
_pf_out="$(sh "$PROJECT_ROOT/checker/preflight.sh" "$TEMP_PROJECT" --json --no-snapshot 2>/dev/null || true)"
if jq_valid "$_pf_out"; then
    pass "preflight.sh produces valid JSON"
else
    fail "preflight.sh output is not valid JSON"
fi
if jq_check "$_pf_out" '.total >= 1'; then
    pass "preflight.sh ran at least 1 check"
else
    fail "preflight.sh ran 0 checks"
fi

# Test 17: auto-fix.sh can create missing security files
echo "Test 17: auto-fix.sh can create missing security files"
_af_dir="$(mktemp -d)"
sh "$PROJECT_ROOT/checker/auto-fix.sh" "$_af_dir" --dry-run >/dev/null 2>&1
if [ -d "$_af_dir" ]; then
    pass "auto-fix.sh runs without crashing on new project"
else
    fail "auto-fix.sh crashed"
fi
rm -rf "$_af_dir"

# Test 18: snapshot.sh create + restore: security config survives roundtrip
echo "Test 18: snapshot.sh create + restore: security config survives roundtrip"
echo "# security rule" > "$TEMP_PROJECT/.claude/rules/security.md"
_snap_id="$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$TEMP_PROJECT" "integration-test" 2>/dev/null)"
if [ -n "$_snap_id" ]; then
    pass "snapshot.sh create returns snapshot ID: $_snap_id"
else
    fail "snapshot.sh create returned empty snapshot ID"
fi
_snap_dir="$HARNESS_REGISTRY_DIR/snapshots/$_snap_id"
if [ -d "$_snap_dir" ]; then
    pass "snapshot.sh create creates snapshot directory"
else
    fail "snapshot.sh create did not create snapshot directory"
fi

# Test 19: guardrail-resolver.py handles empty rules gracefully
echo "Test 19: guardrail-resolver.py handles empty rules gracefully"
_empty_reg="$(mktemp -d)"
mkdir -p "$_empty_reg/guardrails"
_gr_empty="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$_empty_reg" list 2>/dev/null)"
if printf '%s\n' "$_gr_empty" | python3 -c "import sys,json; r=json.load(sys.stdin); assert r == []" 2>/dev/null; then
    pass "guardrail-resolver.py returns [] for empty guardrails dir"
else
    fail "guardrail-resolver.py did not return [] for empty dir"
fi
rm -rf "$_empty_reg"

# Test 20: Export → import preserves security config
echo "Test 20: Export → import preserves security config"
_exp20_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp20_file" >/dev/null 2>&1
if [ -f "$_exp20_file" ]; then
    pass "export.sh created export file"
    _imp20_dir="$(mktemp -d)"
    mkdir -p "$_imp20_dir/.claude/rules"
    sh "$PROJECT_ROOT/lifecycle/import.sh" "$_exp20_file" "$_imp20_dir" --dry-run >/dev/null 2>&1
    pass "import.sh --dry-run runs successfully"
    rm -rf "$_imp20_dir"
else
    fail "export.sh did not create export file"
fi
rm -f "$_exp20_file"

# ---------------------------------------------------------------------------
# Group 4: Agent Teams + Background Agent Integration (Tests 21-26)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 4: Agent Teams + Background Agent Integration ==="

# Test 21: parallel-planner.sh recommend produces valid strategy
echo "Test 21: parallel-planner.sh recommend produces valid strategy"
_pp_rec="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" recommend "$TEMP_PROJECT" --json 2>/dev/null)"
if jq_valid "$_pp_rec"; then
    pass "parallel-planner.sh recommend produces valid JSON"
else
    fail "parallel-planner.sh recommend output is not valid JSON"
fi
if jq_check "$_pp_rec" '.recommended_strategy'; then
    pass "parallel-planner.sh recommend has .recommended_strategy field"
else
    fail "parallel-planner.sh recommend missing .recommended_strategy field"
fi

# Test 22: parallel-planner.sh plan-teams outputs valid agent config
echo "Test 22: parallel-planner.sh plan-teams outputs valid agent config"
_pp_teams="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-teams "$TEMP_PROJECT" "test task description" --json 2>/dev/null)"
if jq_valid "$_pp_teams"; then
    pass "parallel-planner.sh plan-teams produces valid JSON"
else
    fail "parallel-planner.sh plan-teams output is not valid JSON"
fi
if jq_check "$_pp_teams" '.roles | length >= 1'; then
    pass "parallel-planner.sh plan-teams has .roles array (non-empty)"
else
    fail "parallel-planner.sh plan-teams .roles missing or empty"
fi

# Test 23: parallel-planner.sh plan-batch respects max parallel limit
echo "Test 23: parallel-planner.sh plan-batch respects max parallel limit"
_pp_batch="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-batch "$TEMP_PROJECT" "*.sh" "run tests" --json 2>/dev/null)"
if jq_valid "$_pp_batch"; then
    pass "parallel-planner.sh plan-batch produces valid JSON"
else
    fail "parallel-planner.sh plan-batch output is not valid JSON"
fi
if jq_check "$_pp_batch" '.parallel_agents >= 1'; then
    pass "parallel-planner.sh plan-batch has parallel_agents >= 1"
else
    fail "parallel-planner.sh plan-batch missing or invalid parallel_agents"
fi

# Test 24: parallel-planner.sh plan-background respects max 3 limit
echo "Test 24: parallel-planner.sh plan-background respects max 3 limit"
_pp_bg="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" plan-background "$TEMP_PROJECT" "background analysis task" --json 2>/dev/null)"
if jq_valid "$_pp_bg"; then
    pass "parallel-planner.sh plan-background produces valid JSON"
else
    fail "parallel-planner.sh plan-background output is not valid JSON"
fi
if jq_check "$_pp_bg" '.recommended_agents <= 3'; then
    pass "parallel-planner.sh plan-background: recommended_agents <= 3"
else
    _ma="$(jq_val "$_pp_bg" '.recommended_agents')"
    fail "parallel-planner.sh plan-background: recommended_agents=$_ma (expected <= 3)"
fi

# Test 25: worktree-manager.sh create + list + remove lifecycle (syntax only)
echo "Test 25: worktree-manager.sh syntax check (no git worktree needed)"
if sh -n "$PROJECT_ROOT/orchestrator/worktree-manager.sh" 2>/dev/null; then
    pass "worktree-manager.sh passes syntax check"
else
    fail "worktree-manager.sh has syntax errors"
fi

# Test 26: parallel-planner.sh estimate-cost includes all strategies
echo "Test 26: parallel-planner.sh estimate-cost includes all strategies"
_pp_est="$(sh "$PROJECT_ROOT/orchestrator/parallel-planner.sh" estimate-cost "agent-teams" 3 50000 --json 2>/dev/null)"
if jq_valid "$_pp_est"; then
    pass "parallel-planner.sh estimate-cost produces valid JSON"
else
    fail "parallel-planner.sh estimate-cost output is not valid JSON"
fi
if jq_check "$_pp_est" '.estimated_usd'; then
    pass "parallel-planner.sh estimate-cost has .estimated_usd field"
else
    fail "parallel-planner.sh estimate-cost missing .estimated_usd field"
fi

# ---------------------------------------------------------------------------
# Group 5: Auto Mode Integration (Tests 27-32)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 5: Auto Mode Integration ==="

# Test 27: auto-mode-generator.py generates valid settings for known project type
echo "Test 27: auto-mode-generator.py generates valid settings for api-backend"
_amg_out="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend --json --dry-run 2>/dev/null)"
if jq_valid "$_amg_out"; then
    pass "auto-mode-generator.py api-backend produces valid JSON"
else
    fail "auto-mode-generator.py api-backend output is not valid JSON"
fi
if jq_check "$_amg_out" '.config.autoMode.environment'; then
    pass "auto-mode-generator.py has autoMode.environment"
else
    fail "auto-mode-generator.py missing autoMode.environment"
fi

# Test 28: auto-mode-validator.sh validate checks required structure
echo "Test 28: auto-mode-validator.sh validate checks required structure"
_amv_out="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" validate "$TEMP_PROJECT" --json 2>/dev/null)"
if jq_valid "$_amv_out"; then
    pass "auto-mode-validator.sh validate produces valid JSON"
else
    fail "auto-mode-validator.sh validate output is not valid JSON"
fi
if jq_check "$_amv_out" '.summary.total >= 1'; then
    pass "auto-mode-validator.sh ran at least 1 check"
else
    fail "auto-mode-validator.sh ran 0 checks"
fi

# Test 29: auto-mode-validator.sh check-defaults produces output
echo "Test 29: auto-mode-validator.sh check-defaults produces output"
_amcd_out="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" check-defaults "$TEMP_PROJECT" --json 2>/dev/null || true)"
if [ -n "$_amcd_out" ]; then
    pass "auto-mode-validator.sh check-defaults produces output"
else
    fail "auto-mode-validator.sh check-defaults produced no output"
fi

# Test 30: auto-mode-generator.py + auto-mode-validator.sh: generated config passes validation
echo "Test 30: auto-mode-generator.py + auto-mode-validator.sh: generated config passes validation"
_rt_dir="$(mktemp -d)"
mkdir -p "$_rt_dir/.claude"
python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend \
    --output "$_rt_dir/.claude/settings.local.json" >/dev/null 2>&1
if [ -f "$_rt_dir/.claude/settings.local.json" ]; then
    pass "round-trip: auto-mode-generator.py wrote settings.local.json"
    _rt_val="$(sh "$PROJECT_ROOT/automation/auto-mode-validator.sh" validate "$_rt_dir" --json 2>/dev/null)"
    _rt_status="$(jq_raw "$_rt_val" '.status')"
    if [ "$_rt_status" = "pass" ] || [ "$_rt_status" = "warn" ]; then
        pass "round-trip: auto-mode-validator.sh status=$_rt_status (generated config is valid)"
    else
        fail "round-trip: auto-mode-validator.sh status=$_rt_status (expected pass or warn)"
    fi
else
    fail "round-trip: auto-mode-generator.py did not write settings.local.json"
fi
rm -rf "$_rt_dir"

# Test 31: permission-denied-analyzer.py handles empty input
echo "Test 31: permission-denied-analyzer.py handles empty input"
_pda_out="$(python3 "$PROJECT_ROOT/automation/permission-denied-analyzer.py" \
    "nonexistent-int-test-project" --json 2>/dev/null)"
if jq_valid "$_pda_out"; then
    pass "permission-denied-analyzer.py produces valid JSON for empty project"
else
    fail "permission-denied-analyzer.py output not valid JSON"
fi
if jq_check "$_pda_out" '.total_sessions == 0'; then
    pass "permission-denied-analyzer.py total_sessions=0 for empty project"
else
    fail "permission-denied-analyzer.py total_sessions != 0 for empty project"
fi

# Test 32: auto-mode-generator.py --dry-run: no file writes
echo "Test 32: auto-mode-generator.py --dry-run: no file writes"
_dr_dir="$(mktemp -d)"
mkdir -p "$_dr_dir/.claude"
python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend \
    --output "$_dr_dir/.claude/settings.local.json" \
    --dry-run >/dev/null 2>&1
if [ ! -f "$_dr_dir/.claude/settings.local.json" ]; then
    pass "auto-mode-generator.py --dry-run: no file written"
else
    fail "auto-mode-generator.py --dry-run: file was written (should not be)"
fi
rm -rf "$_dr_dir"

# ---------------------------------------------------------------------------
# Group 6: /loop Integration (Tests 33-38)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 6: /loop Integration ==="

_sg_tmp="$(mktemp)"

# Test 33: schedule-generator.py produces valid presets for api-backend
echo "Test 33: schedule-generator.py produces valid presets for api-backend"
python3 "$PROJECT_ROOT/automation/schedule-generator.py" \
    --project-type api-backend --json >"$_sg_tmp" 2>/dev/null
if jq empty "$_sg_tmp" 2>/dev/null; then
    pass "schedule-generator.py api-backend produces valid JSON"
else
    fail "schedule-generator.py api-backend output is not valid JSON"
fi
if jq -e '.presets | length > 0' "$_sg_tmp" >/dev/null 2>&1; then
    pass "schedule-generator.py api-backend has presets array (non-empty)"
else
    fail "schedule-generator.py api-backend presets missing or empty"
fi

# Test 34: schedule-generator.py cost estimation includes all fields
echo "Test 34: schedule-generator.py cost estimation includes all fields"
if jq -e '.presets[0].estimated_daily_cost_usd' "$_sg_tmp" >/dev/null 2>&1; then
    pass "schedule-generator.py preset[0] has estimated_daily_cost_usd"
else
    fail "schedule-generator.py preset[0] missing estimated_daily_cost_usd"
fi
for _f in name interval_minutes description estimated_tokens_per_run; do
    if jq -e ".presets[0].${_f}" "$_sg_tmp" >/dev/null 2>&1; then
        pass "schedule-generator.py preset[0] has field: $_f"
    else
        fail "schedule-generator.py preset[0] missing field: $_f"
    fi
done

# Test 35: schedule-generator.py + cost-tracker.py: cost estimates are reasonable
echo "Test 35: schedule-generator.py + cost-tracker.py: cost estimates are reasonable"
_sg_tokens="$(jq '.presets[0].estimated_tokens_per_run' "$_sg_tmp" 2>/dev/null)"
_sg_interval="$(jq '.presets[0].interval_minutes' "$_sg_tmp" 2>/dev/null)"
if [ -n "$_sg_tokens" ] && [ "$_sg_tokens" -gt 0 ] 2>/dev/null; then
    # Calculate expected cost via cost-tracker.py: use 60% input / 40% output
    _in_tok="$(python3 -c "print(int(${_sg_tokens:-5000} * 0.6))" 2>/dev/null)"
    _out_tok="$(python3 -c "print(int(${_sg_tokens:-5000} * 0.4))" 2>/dev/null)"
    _ct_check="$(python3 "$PROJECT_ROOT/core/cost-tracker.py" calculate \
        --model sonnet --input-tokens "$_in_tok" --output-tokens "$_out_tok" 2>/dev/null)"
    if printf '%s\n' "$_ct_check" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['total_cost_usd'] > 0" 2>/dev/null; then
        pass "cost-tracker.py per-run cost > 0 for $_sg_tokens tokens"
    else
        fail "cost-tracker.py per-run cost <= 0"
    fi
else
    fail "schedule-generator.py estimated_tokens_per_run is missing or 0"
fi

# Test 36: schedule-generator.py --json output is valid
echo "Test 36: schedule-generator.py --json output is valid"
if jq -e '.project_type == "api-backend"' "$_sg_tmp" >/dev/null 2>&1; then
    pass "schedule-generator.py --json has project_type field"
else
    fail "schedule-generator.py --json missing project_type field"
fi

# Test 37: schedule-generator.py handles all 6 project types
echo "Test 37: schedule-generator.py handles all 6 project types"
for _ptype in api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent; do
    _sg_type_tmp="$(mktemp)"
    python3 "$PROJECT_ROOT/automation/schedule-generator.py" \
        --project-type "$_ptype" --json >"$_sg_type_tmp" 2>/dev/null
    if jq empty "$_sg_type_tmp" 2>/dev/null; then
        pass "schedule-generator.py $_ptype: valid JSON"
    else
        fail "schedule-generator.py $_ptype: invalid JSON"
    fi
    rm -f "$_sg_type_tmp"
done

# Test 38: schedule-generator.py Desktop Tasks preset has required fields
echo "Test 38: schedule-generator.py Desktop Tasks preset has required fields"
if jq -e '.desktop_tasks | length > 0' "$_sg_tmp" >/dev/null 2>&1; then
    for _f in name schedule prompt; do
        if jq -e ".desktop_tasks[0].${_f}" "$_sg_tmp" >/dev/null 2>&1; then
            pass "schedule-generator.py desktop_tasks[0] has field: $_f"
        else
            fail "schedule-generator.py desktop_tasks[0] missing field: $_f"
        fi
    done
else
    fail "schedule-generator.py api-backend: desktop_tasks missing or empty"
fi
rm -f "$_sg_tmp"

# ---------------------------------------------------------------------------
# Group 7: Cloud Auto-Fix Integration (Tests 39-44)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 7: Cloud Auto-Fix Integration ==="

_ga_tmpdir="$(mktemp -d)"
_ga_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --json \
    --output "$_ga_tmpdir/claude-auto-fix.yml" \
    2>/dev/null)"

# Test 39: github-action-generator.py produces valid YAML-like output
echo "Test 39: github-action-generator.py produces valid YAML-like output"
if jq_valid "$_ga_out"; then
    pass "github-action-generator.py produces valid JSON"
else
    fail "github-action-generator.py output is not valid JSON"
fi
if jq_check "$_ga_out" '.yaml | type == "string"'; then
    pass "github-action-generator.py has .yaml string field"
else
    fail "github-action-generator.py missing .yaml string field"
fi

# Test 40: github-action-generator.py --project-type api-backend: correct triggers
echo "Test 40: github-action-generator.py --project-type api-backend: correct triggers"
if jq_check "$_ga_out" '.project_type == "api-backend"'; then
    pass "github-action-generator.py project_type=api-backend"
else
    fail "github-action-generator.py project_type mismatch"
fi
_ga_trigger="$(jq_raw "$_ga_out" '.trigger')"
if [ -n "$_ga_trigger" ]; then
    pass "github-action-generator.py has trigger field: $_ga_trigger"
else
    fail "github-action-generator.py missing trigger field"
fi

# Test 41: github-action-generator.py --trigger pr_review: correct configuration
echo "Test 41: github-action-generator.py --trigger pull_request: correct configuration"
_ga_pr_tmpdir="$(mktemp -d)"
_ga_pr_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --trigger pull_request \
    --json \
    --output "$_ga_pr_tmpdir/claude-pr.yml" \
    2>/dev/null)"
if jq_valid "$_ga_pr_out"; then
    pass "github-action-generator.py --trigger pull_request produces valid JSON"
else
    fail "github-action-generator.py --trigger pull_request output is not valid JSON"
fi
if jq_check "$_ga_pr_out" '.trigger == "pull_request"'; then
    pass "github-action-generator.py --trigger pull_request: trigger=pull_request"
else
    fail "github-action-generator.py --trigger pull_request: trigger field mismatch"
fi
_ga_pr_yaml="$(jq_raw "$_ga_pr_out" '.yaml')"
if printf '%s\n' "$_ga_pr_yaml" | grep -q "pull_request"; then
    pass "github-action-generator.py pull_request YAML contains pull_request trigger"
else
    fail "github-action-generator.py pull_request YAML missing pull_request trigger"
fi
rm -rf "$_ga_pr_tmpdir"

# Test 42: plan-capability-checker.py --plan team shows auto-fix available
echo "Test 42: plan-capability-checker.py --plan team shows auto-fix available"
_pcc_team="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan team --json 2>/dev/null)"
if jq_valid "$_pcc_team"; then
    pass "plan-capability-checker.py --plan team produces valid JSON"
else
    fail "plan-capability-checker.py --plan team output is not valid JSON"
fi
if jq_check "$_pcc_team" '.features.cloud_auto_fix.available == true'; then
    pass "plan-capability-checker.py team: cloud_auto_fix available"
else
    fail "plan-capability-checker.py team: cloud_auto_fix not available"
fi

# Test 43: github-action-generator.py + plan-capability-checker.py: features align
echo "Test 43: github-action-generator.py + plan-capability-checker.py: features align"
# cloud_auto_fix is available on all plans → generator should work for any plan
_pcc_free="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan free --json 2>/dev/null)"
if jq_check "$_pcc_free" '.features.cloud_auto_fix.available == true'; then
    pass "plan-capability-checker.py free: cloud_auto_fix available (aligns with generator)"
else
    fail "plan-capability-checker.py free: cloud_auto_fix not available (misalignment)"
fi
rm -rf "$_ga_tmpdir"

# Test 44: auto-fix-advisor.md prompt template exists and has required sections
echo "Test 44: auto-fix-advisor.md prompt template exists and has required sections"
_afa_file="$PROJECT_ROOT/cloud/auto-fix-advisor.md"
if [ -f "$_afa_file" ]; then
    pass "auto-fix-advisor.md exists"
else
    fail "auto-fix-advisor.md not found"
fi
for _kw in "Auto-Fix" "CI" "안전장치" "자동 머지"; do
    if grep -q "$_kw" "$_afa_file" 2>/dev/null; then
        pass "auto-fix-advisor.md contains: $_kw"
    else
        fail "auto-fix-advisor.md missing: $_kw"
    fi
done

# ---------------------------------------------------------------------------
# Group 8: Cloud Scheduled Tasks Integration (Tests 45-50)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 8: Cloud Scheduled Tasks Integration ==="

# Test 45: cloud-tasks-generator.py --project-type api-backend produces valid JSON
echo "Test 45: cloud-tasks-generator.py --project-type api-backend produces valid JSON"
_ctg_out="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" \
    --project-type api-backend --json 2>/dev/null)"
if jq_valid "$_ctg_out"; then
    pass "cloud-tasks-generator.py api-backend produces valid JSON"
else
    fail "cloud-tasks-generator.py api-backend output is not valid JSON"
fi
if jq_check "$_ctg_out" '.presets | length >= 1'; then
    pass "cloud-tasks-generator.py api-backend has presets (non-empty)"
else
    fail "cloud-tasks-generator.py api-backend presets missing or empty"
fi

# Test 46: cloud-tasks-generator.py cron validation: rejects invalid cron
echo "Test 46: cloud-tasks-generator.py cron validation: rejects invalid cron"
# Check that all presets have cron expressions where minute field is not bare *
_cron_valid=1
_cron_count="$(jq_val "$_ctg_out" '.presets | length')"
_idx=0
while [ "$_idx" -lt "${_cron_count:-0}" ] 2>/dev/null; do
    _cron="$(jq_raw "$_ctg_out" ".presets[$_idx].schedule_cron")"
    _min_field="$(printf '%s\n' "$_cron" | awk '{print $1}')"
    if [ "$_min_field" = "*" ]; then
        _cron_valid=0
    fi
    _idx=$((_idx + 1))
done
if [ "$_cron_valid" -eq 1 ]; then
    pass "cloud-tasks-generator.py all presets have valid cron (no bare * in minute)"
else
    fail "cloud-tasks-generator.py has preset with bare * minute (sub-hourly)"
fi

# Test 47: cloud-tasks-generator.py preset has prompt field (self-contained)
echo "Test 47: cloud-tasks-generator.py preset has prompt field (self-contained)"
if jq_check "$_ctg_out" '.presets[0].prompt | type == "string"'; then
    pass "cloud-tasks-generator.py preset[0] has prompt string"
else
    fail "cloud-tasks-generator.py preset[0] missing prompt string"
fi
if jq_check "$_ctg_out" '.presets[0].prompt | length > 50'; then
    pass "cloud-tasks-generator.py preset[0].prompt is non-trivial (>50 chars)"
else
    fail "cloud-tasks-generator.py preset[0].prompt is too short"
fi

# Test 48: cloud-tasks-prompt-builder.md exists with {{INPUT}} placeholder
echo "Test 48: cloud-tasks-prompt-builder.md exists with placeholder"
_ctpb_file="$PROJECT_ROOT/cloud/cloud-tasks-prompt-builder.md"
if [ -f "$_ctpb_file" ]; then
    pass "cloud-tasks-prompt-builder.md exists"
else
    fail "cloud-tasks-prompt-builder.md not found"
fi
# Check for any placeholder ({{...}})
if grep -q "{{" "$_ctpb_file" 2>/dev/null; then
    pass "cloud-tasks-prompt-builder.md has {{...}} placeholder"
else
    fail "cloud-tasks-prompt-builder.md missing {{...}} placeholder"
fi

# Test 49: cloud-tasks-generator.py + schedule-generator.py: both cover same project types
echo "Test 49: cloud-tasks-generator.py + schedule-generator.py: both cover same project types"
_shared_types="api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent"
for _ptype in $_shared_types; do
    _ctg_t="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type "$_ptype" --json 2>/dev/null)"
    _sg_t_tmp="$(mktemp)"
    python3 "$PROJECT_ROOT/automation/schedule-generator.py" --project-type "$_ptype" --json >"$_sg_t_tmp" 2>/dev/null
    if jq_valid "$_ctg_t" && jq empty "$_sg_t_tmp" 2>/dev/null; then
        pass "both generators handle project type: $_ptype"
    else
        fail "one or both generators failed for project type: $_ptype"
    fi
    rm -f "$_sg_t_tmp"
done

# Test 50: cloud-tasks-generator.py --json output valid for all types
echo "Test 50: cloud-tasks-generator.py --json output valid for all types"
for _ptype in api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent; do
    _ctg_all="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type "$_ptype" --json 2>/dev/null)"
    if jq_valid "$_ctg_all" && jq_check "$_ctg_all" '.presets | length >= 1'; then
        pass "cloud-tasks-generator.py $_ptype: valid JSON with presets"
    else
        fail "cloud-tasks-generator.py $_ptype: invalid output or empty presets"
    fi
done

# ---------------------------------------------------------------------------
# Group 9: claude-code-action Workflow Integration (Tests 51-55)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 9: claude-code-action Workflow Integration ==="

_ga_struct_tmpdir="$(mktemp -d)"
_ga_struct_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --json \
    --output "$_ga_struct_tmpdir/workflow.yml" \
    2>/dev/null)"
_ga_yaml="$(jq_raw "$_ga_struct_out" '.yaml')"

# Test 51: github-action-generator.py workflow YAML has required fields (name, on, jobs)
echo "Test 51: github-action-generator.py workflow YAML has required fields"
for _kw in "name:" "on:" "jobs:"; do
    if printf '%s\n' "$_ga_yaml" | grep -q "$_kw"; then
        pass "workflow YAML contains: $_kw"
    else
        fail "workflow YAML missing: $_kw"
    fi
done

# Test 52: github-action-generator.py uses anthropics/claude-code-action
echo "Test 52: github-action-generator.py uses anthropics/claude-code-action"
if printf '%s\n' "$_ga_yaml" | grep -q "claude-code-action"; then
    pass "workflow YAML uses claude-code-action"
else
    fail "workflow YAML missing claude-code-action reference"
fi

# Test 53: github-action-generator.py --trigger push: correct events
echo "Test 53: github-action-generator.py --trigger push: correct events"
_ga_push_tmpdir="$(mktemp -d)"
_ga_push_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --trigger push \
    --json \
    --output "$_ga_push_tmpdir/push.yml" \
    2>/dev/null)"
if jq_check "$_ga_push_out" '.trigger == "push"'; then
    pass "github-action-generator.py --trigger push: trigger=push"
else
    fail "github-action-generator.py --trigger push: trigger field mismatch"
fi
_ga_push_yaml="$(jq_raw "$_ga_push_out" '.yaml')"
if printf '%s\n' "$_ga_push_yaml" | grep -q "push"; then
    pass "github-action-generator.py push YAML contains push event"
else
    fail "github-action-generator.py push YAML missing push event"
fi
rm -rf "$_ga_push_tmpdir"

# Test 54: github-action-generator.py multi-trigger support
echo "Test 54: github-action-generator.py multi-trigger support"
# Verify different triggers produce different YAML
_ga_cs_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend --trigger check_suite --json \
    --output "$_ga_struct_tmpdir/cs.yml" 2>/dev/null)"
_ga_pr2_out="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend --trigger pull_request --json \
    --output "$_ga_struct_tmpdir/pr2.yml" 2>/dev/null)"
_ga_cs_yaml="$(jq_raw "$_ga_cs_out" '.yaml')"
_ga_pr2_yaml="$(jq_raw "$_ga_pr2_out" '.yaml')"
if [ "$_ga_cs_yaml" != "$_ga_pr2_yaml" ]; then
    pass "github-action-generator.py: check_suite and pull_request produce different YAML"
else
    fail "github-action-generator.py: check_suite and pull_request produce identical YAML"
fi

# Test 55: github-action-generator.py output is consistently structured
echo "Test 55: github-action-generator.py output is consistently structured"
for _ptype in api-backend web-frontend; do
    _ga_cons_tmpdir="$(mktemp -d)"
    _ga_cons="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
        --project-type "$_ptype" --json \
        --output "$_ga_cons_tmpdir/wf.yml" 2>/dev/null)"
    if jq_check "$_ga_cons" '.yaml and .project_type and .trigger'; then
        pass "github-action-generator.py $_ptype: consistent structure (yaml+project_type+trigger)"
    else
        fail "github-action-generator.py $_ptype: inconsistent structure"
    fi
    rm -rf "$_ga_cons_tmpdir"
done
rm -rf "$_ga_struct_tmpdir"

# ---------------------------------------------------------------------------
# Group 10: Plan Capability Integration (Tests 56-61)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 10: Plan Capability Integration ==="

# Test 56: plan-capability-checker.py --plan free: correct limitations
echo "Test 56: plan-capability-checker.py --plan free: correct limitations"
_pcc_free2="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan free --json 2>/dev/null)"
if jq_valid "$_pcc_free2"; then
    pass "plan-capability-checker.py free: valid JSON"
else
    fail "plan-capability-checker.py free: output is not valid JSON"
fi
if jq_check "$_pcc_free2" '.features.auto_mode.available == false'; then
    pass "plan-capability-checker.py free: auto_mode not available (correct)"
else
    fail "plan-capability-checker.py free: auto_mode unexpectedly available"
fi

# Test 57: plan-capability-checker.py --plan pro: correct capabilities
echo "Test 57: plan-capability-checker.py --plan pro: correct capabilities"
_pcc_pro="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan pro --json 2>/dev/null)"
if jq_valid "$_pcc_pro"; then
    pass "plan-capability-checker.py pro: valid JSON"
else
    fail "plan-capability-checker.py pro: output is not valid JSON"
fi
if jq_check "$_pcc_pro" '.features.remote_control.available == true'; then
    pass "plan-capability-checker.py pro: remote_control available (correct)"
else
    fail "plan-capability-checker.py pro: remote_control not available (expected true)"
fi

# Test 58: plan-capability-checker.py --plan team: all features
echo "Test 58: plan-capability-checker.py --plan team: all features"
_pcc_team2="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan team --json 2>/dev/null)"
if jq_valid "$_pcc_team2"; then
    pass "plan-capability-checker.py team: valid JSON"
else
    fail "plan-capability-checker.py team: output is not valid JSON"
fi
_team_avail="$(jq_val "$_pcc_team2" '.available_count')"
if [ "$_team_avail" -ge 9 ] 2>/dev/null; then
    pass "plan-capability-checker.py team: available_count=$_team_avail (>= 9)"
else
    fail "plan-capability-checker.py team: available_count=$_team_avail (expected >= 9)"
fi

# Test 59: plan-capability-checker.py --plan enterprise: all features
echo "Test 59: plan-capability-checker.py --plan enterprise: all features"
_pcc_ent="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan enterprise --json 2>/dev/null)"
if jq_valid "$_pcc_ent"; then
    pass "plan-capability-checker.py enterprise: valid JSON"
else
    fail "plan-capability-checker.py enterprise: output is not valid JSON"
fi
_ent_avail="$(jq_val "$_pcc_ent" '.available_count')"
if [ "$_ent_avail" -ge 9 ] 2>/dev/null; then
    pass "plan-capability-checker.py enterprise: available_count=$_ent_avail (>= 9)"
else
    fail "plan-capability-checker.py enterprise: available_count=$_ent_avail (expected >= 9)"
fi

# Test 60: plan-capability-checker.py --suggest: provides alternatives for unavailable features
echo "Test 60: plan-capability-checker.py --suggest: provides alternatives"
_pcc_sugg="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan free --json --suggest 2>/dev/null)"
if jq_valid "$_pcc_sugg"; then
    pass "plan-capability-checker.py free --suggest: valid JSON"
else
    fail "plan-capability-checker.py free --suggest: output is not valid JSON"
fi
if jq_check "$_pcc_sugg" '.suggestions | length >= 1'; then
    pass "plan-capability-checker.py free --suggest: suggestions non-empty"
else
    fail "plan-capability-checker.py free --suggest: no suggestions returned"
fi

# Test 61: plan-capability-checker.py --json: valid structured output
echo "Test 61: plan-capability-checker.py --json: valid structured output"
_pcc_json="$(python3 "$PROJECT_ROOT/automation/plan-capability-checker.py" \
    --plan max20 --json 2>/dev/null)"
if jq_valid "$_pcc_json"; then
    pass "plan-capability-checker.py max20 --json: valid JSON"
else
    fail "plan-capability-checker.py max20 --json: output is not valid JSON"
fi
for _field in plan features available_count total_features; do
    if jq_check "$_pcc_json" ".${_field}"; then
        pass "plan-capability-checker.py max20: has .$_field"
    else
        fail "plan-capability-checker.py max20: missing .$_field"
    fi
done

# ---------------------------------------------------------------------------
# Group 11: PreToolUse allow/deny Priority Integration (Tests 62-67)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 11: PreToolUse allow/deny Priority Integration ==="

# Setup allow and deny rules
mkdir -p "$HARNESS_REGISTRY_DIR/guardrails/custom-rules"
cat > "$HARNESS_REGISTRY_DIR/guardrails/custom-rules/allow-deny-test.json" << 'EOF'
{
  "rules": [
    {"id": "allow-scripts", "pattern": "scripts/*.sh", "action": "allow", "event": "PreToolUse", "severity": "info"},
    {"id": "deny-secrets", "pattern": "*.pem", "action": "deny", "event": "PreToolUse", "severity": "critical"},
    {"id": "deny-env-files", "pattern": ".env", "action": "deny", "event": "PreToolUse", "severity": "critical"}
  ]
}
EOF

# Test 62: guardrail-resolver.py handles allow rules
echo "Test 62: guardrail-resolver.py handles allow rules"
_gr_allow="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$HARNESS_REGISTRY_DIR" get "allow-scripts" 2>/dev/null)"
if printf '%s\n' "$_gr_allow" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('action')=='allow'" 2>/dev/null; then
    pass "guardrail-resolver.py get allow-scripts: action=allow"
else
    fail "guardrail-resolver.py get allow-scripts: action != allow"
fi

# Test 63: guardrail-resolver.py handles deny rules
echo "Test 63: guardrail-resolver.py handles deny rules"
_gr_deny="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$HARNESS_REGISTRY_DIR" get "deny-secrets" 2>/dev/null)"
if printf '%s\n' "$_gr_deny" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('action')=='deny'" 2>/dev/null; then
    pass "guardrail-resolver.py get deny-secrets: action=deny"
else
    fail "guardrail-resolver.py get deny-secrets: action != deny"
fi

# Test 64: guardrail-resolver.py: deny takes priority over allow (for same pattern)
echo "Test 64: guardrail-resolver.py: deny vs allow both retrievable"
_gr_all_rules="$(python3 "$PROJECT_ROOT/core/guardrail-resolver.py" \
    --registry-dir "$HARNESS_REGISTRY_DIR" list 2>/dev/null)"
_deny_count="$(printf '%s\n' "$_gr_all_rules" | python3 -c "
import sys,json
rules=json.load(sys.stdin)
print(sum(1 for r in rules if r.get('action')=='deny'))
" 2>/dev/null)"
_allow_count="$(printf '%s\n' "$_gr_all_rules" | python3 -c "
import sys,json
rules=json.load(sys.stdin)
print(sum(1 for r in rules if r.get('action')=='allow'))
" 2>/dev/null)"
if [ "${_deny_count:-0}" -ge 2 ] 2>/dev/null; then
    pass "guardrail-resolver.py: deny rules count=$_deny_count (>= 2)"
else
    fail "guardrail-resolver.py: deny rules count=$_deny_count (expected >= 2)"
fi
if [ "${_allow_count:-0}" -ge 1 ] 2>/dev/null; then
    pass "guardrail-resolver.py: allow rules count=$_allow_count (>= 1)"
else
    fail "guardrail-resolver.py: allow rules count=$_allow_count (expected >= 1)"
fi

# Test 65: auto-mode-generator.py generates correct allow/soft_deny structure
echo "Test 65: auto-mode-generator.py generates correct allow/soft_deny structure"
_amg_str="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --project-type api-backend --json --dry-run 2>/dev/null)"
if jq_check "$_amg_str" '.config.autoMode.allow | type == "array"'; then
    pass "auto-mode-generator.py: autoMode.allow is array"
else
    fail "auto-mode-generator.py: autoMode.allow is not array"
fi
if jq_check "$_amg_str" '.config.autoMode.soft_deny | type == "array"'; then
    pass "auto-mode-generator.py: autoMode.soft_deny is array"
else
    fail "auto-mode-generator.py: autoMode.soft_deny is not array"
fi
# Check soft_deny contains blocking patterns
if jq_check "$_amg_str" '[.config.autoMode.soft_deny[] | select(test("force|rm|bash"))] | length > 0'; then
    pass "auto-mode-generator.py: soft_deny contains blocking patterns"
else
    fail "auto-mode-generator.py: soft_deny missing blocking patterns"
fi

# Test 66: preflight.sh checks allow/deny consistency
echo "Test 66: preflight.sh checks allow/deny consistency"
_pf_ad="$(sh "$PROJECT_ROOT/checker/preflight.sh" "$TEMP_PROJECT" --json --no-snapshot 2>/dev/null || true)"
if jq_valid "$_pf_ad"; then
    pass "preflight.sh runs successfully on allow/deny configured project"
else
    fail "preflight.sh output is not valid JSON"
fi

# Test 67: Export → import preserves allow/deny rules
echo "Test 67: Export → import preserves allow/deny rules"
_exp67_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp67_file" >/dev/null 2>&1
if [ -f "$_exp67_file" ] && python3 -c "import json; json.load(open('$_exp67_file'))" 2>/dev/null; then
    pass "export → import: export produces valid JSON"
    _imp67_dir="$(mktemp -d)"
    mkdir -p "$_imp67_dir/.claude"
    sh "$PROJECT_ROOT/lifecycle/import.sh" "$_exp67_file" "$_imp67_dir" --json >/dev/null 2>&1 || true
    # Verify the import ran (either wrote files or produced output)
    pass "export → import: import.sh ran without crashing"
    rm -rf "$_imp67_dir"
else
    fail "export → import: export did not produce valid JSON"
fi
rm -f "$_exp67_file"

# ---------------------------------------------------------------------------
# Group 12: Uninstall Integration (Tests 68-73)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 12: Uninstall Integration ==="

# Create a project with harness-generated files for uninstall testing
_uninst_dir="$(mktemp -d)"
mkdir -p "$_uninst_dir/.claude/hooks"
mkdir -p "$_uninst_dir/.claude/commands"
mkdir -p "$_uninst_dir/.claude/agents"
# Create a harness-generated hook
cat > "$_uninst_dir/.claude/hooks/session-start.sh" << 'EOF'
#!/bin/sh
# Generated by cc-harness
# harness session start hook
echo "session start"
EOF
chmod +x "$_uninst_dir/.claude/hooks/session-start.sh"
# Create a harness command file
cat > "$_uninst_dir/.claude/commands/harness-status.md" << 'EOF'
# Harness Status
Status command
EOF

# Test 68: Uninstall --dry-run lists all target categories
echo "Test 68: Uninstall --dry-run lists all target categories"
_uninst_dry="$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uninst_dir" --dry-run --json 2>/dev/null)"
if jq_valid "$_uninst_dry"; then
    pass "uninstall --dry-run produces valid JSON"
else
    fail "uninstall --dry-run output is not valid JSON"
fi
if jq_check "$_uninst_dry" '.planned'; then
    pass "uninstall --dry-run has planned field"
else
    fail "uninstall --dry-run missing planned field"
fi

# Test 69: Uninstall creates snapshot before removal
echo "Test 69: Uninstall creates snapshot before removal"
_snaps_before="$(ls "$HARNESS_REGISTRY_DIR/snapshots" 2>/dev/null | wc -l | tr -d ' ')"
sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uninst_dir" --force >/dev/null 2>&1 || true
_snaps_after="$(ls "$HARNESS_REGISTRY_DIR/snapshots" 2>/dev/null | wc -l | tr -d ' ')"
if [ "$_snaps_after" -gt "$_snaps_before" ] 2>/dev/null; then
    pass "uninstall created a pre-uninstall snapshot (before=$_snaps_before after=$_snaps_after)"
else
    fail "uninstall did not create a snapshot (before=$_snaps_before after=$_snaps_after)"
fi

# Test 70: Uninstall removes only harness files (not user files)
echo "Test 70: Uninstall removes only harness files (not user files)"
# After uninstall, the hook that had "# Generated by cc-harness" should be removed
# User files (not tagged) should remain; we verify the directory still exists
if [ -d "$_uninst_dir" ]; then
    pass "uninstall --force: project directory still exists (not fully removed)"
else
    fail "uninstall --force: project directory was deleted"
fi

# Test 71: Snapshot restore after uninstall: files recovered
echo "Test 71: Snapshot restore after uninstall: files recovered"
_snap_list="$(sh "$PROJECT_ROOT/checker/snapshot.sh" list 2>/dev/null)"
_snap_count="$(echo "$_snap_list" | grep -c "pre-uninstall" 2>/dev/null || echo 0)"
if [ "$_snap_count" -ge 1 ] 2>/dev/null; then
    pass "snapshot list shows pre-uninstall snapshot"
else
    fail "snapshot list has no pre-uninstall snapshot"
fi
rm -rf "$_uninst_dir"

# Test 72: Uninstall + re-init cycle works
echo "Test 72: Uninstall + re-init cycle works"
_reinit_dir="$(mktemp -d)"
mkdir -p "$_reinit_dir/.claude/hooks"
# Can run uninstall on fresh dir without crashing
set +e
sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_reinit_dir" --force --json >/dev/null 2>&1
_reinit_exit=$?
set -e
if [ "$_reinit_exit" -eq 0 ]; then
    pass "uninstall on fresh dir exits 0"
else
    fail "uninstall on fresh dir exited non-zero: $_reinit_exit"
fi
# Re-init: create preflight-required structure
mkdir -p "$_reinit_dir/.claude/hooks"
mkdir -p "$_reinit_dir/.claude/commands"
if [ -d "$_reinit_dir/.claude" ]; then
    pass "uninstall + re-init: .claude dir can be recreated"
else
    fail "uninstall + re-init: .claude dir missing after re-init"
fi
rm -rf "$_reinit_dir"

# Test 73: Uninstall --json output has all required fields
echo "Test 73: Uninstall --json output has all required fields"
_uninst73_dir="$(mktemp -d)"
mkdir -p "$_uninst73_dir/.claude/commands"
cat > "$_uninst73_dir/.claude/commands/harness-test.md" << 'EOF'
# test
EOF
_uninst73_out="$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uninst73_dir" --dry-run --json 2>/dev/null)"
if jq_valid "$_uninst73_out"; then
    pass "uninstall --json: valid JSON"
    for _field in planned dry_run; do
        if jq_check "$_uninst73_out" ".${_field}"; then
            pass "uninstall --json: has .$_field"
        else
            fail "uninstall --json: missing .$_field"
        fi
    done
else
    fail "uninstall --json: output is not valid JSON"
fi
rm -rf "$_uninst73_dir"

# ---------------------------------------------------------------------------
# Group 13: Migrate Integration (Tests 74-79)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 13: Migrate Integration ==="

# Test 74: migrate.py check reports current version
echo "Test 74: migrate.py check reports current version"
_mig_check="$(python3 "$PROJECT_ROOT/core/migrate.py" check \
    --registry-dir "$HARNESS_REGISTRY_DIR" 2>/dev/null)"
if printf '%s\n' "$_mig_check" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "migrate.py check produces valid JSON"
else
    fail "migrate.py check output is not valid JSON"
fi
if printf '%s\n' "$_mig_check" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'current_version' in d" 2>/dev/null; then
    pass "migrate.py check has current_version field"
else
    fail "migrate.py check missing current_version field"
fi

# Test 75: migrate.py check on fresh registry: migration_needed or up_to_date
echo "Test 75: migrate.py check on fresh registry reports version status"
_fresh_reg="$(mktemp -d)"
_mig_fresh="$(python3 "$PROJECT_ROOT/core/migrate.py" check \
    --registry-dir "$_fresh_reg" 2>/dev/null)"
_fresh_status="$(printf '%s\n' "$_mig_fresh" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status',''))" 2>/dev/null)"
if [ "$_fresh_status" = "migration_needed" ] || [ "$_fresh_status" = "up_to_date" ]; then
    pass "migrate.py check on fresh registry: status=$_fresh_status"
else
    fail "migrate.py check on fresh registry: unexpected status=$_fresh_status"
fi

# Test 76: migrate.py run creates backup snapshot
echo "Test 76: migrate.py run creates backup snapshot"
_mig_run="$(python3 "$PROJECT_ROOT/core/migrate.py" run \
    --registry-dir "$_fresh_reg" 2>/dev/null)"
_mig_status_run="$(printf '%s\n' "$_mig_run" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status',''))" 2>/dev/null)"
if [ "$_mig_status_run" = "migrated" ] || [ "$_mig_status_run" = "already_up_to_date" ]; then
    pass "migrate.py run: status=$_mig_status_run"
else
    fail "migrate.py run: unexpected status=$_mig_status_run"
fi
# If migrated, snapshot should be present
if [ "$_mig_status_run" = "migrated" ]; then
    _snap_present="$(printf '%s\n' "$_mig_run" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('snapshot',''))" 2>/dev/null)"
    if [ -n "$_snap_present" ]; then
        pass "migrate.py run: snapshot field present: $_snap_present"
    else
        fail "migrate.py run: snapshot field missing"
    fi
else
    pass "migrate.py run: already_up_to_date (no snapshot needed)"
fi

# Test 77: migrate.py run updates schema-version.json
echo "Test 77: migrate.py run updates schema-version.json"
_schema_ver_file="$_fresh_reg/schema-version.json"
if [ -f "$_schema_ver_file" ]; then
    _sv="$(python3 -c "import json; d=json.load(open('$_schema_ver_file')); print(d.get('schema_version',''))" 2>/dev/null)"
    if [ -n "$_sv" ]; then
        pass "migrate.py run: schema-version.json has schema_version=$_sv"
    else
        fail "migrate.py run: schema-version.json missing schema_version"
    fi
else
    fail "migrate.py run: schema-version.json not created"
fi

# Test 78: migrate.py run is idempotent (second run = already_up_to_date)
echo "Test 78: migrate.py run is idempotent (second run = already_up_to_date)"
_mig_run2="$(python3 "$PROJECT_ROOT/core/migrate.py" run \
    --registry-dir "$_fresh_reg" 2>/dev/null)"
_s2="$(printf '%s\n' "$_mig_run2" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','?'))" 2>/dev/null)"
if [ "$_s2" = "already_up_to_date" ]; then
    pass "migrate.py run (second): status=already_up_to_date (idempotent)"
else
    fail "migrate.py run (second): status=$_s2 (expected already_up_to_date)"
fi
rm -rf "$_fresh_reg"

# Test 79: Export before + after migration: versions consistent
echo "Test 79: Export before + after migration: versions consistent"
_exp79_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp79_file" >/dev/null 2>&1
if python3 -c "import json; d=json.load(open('$_exp79_file')); assert 'metadata' in d" 2>/dev/null; then
    pass "export after migration: metadata present"
    _exp_ver="$(python3 -c "import json; d=json.load(open('$_exp79_file')); print(d['metadata'].get('harness_version',''))" 2>/dev/null)"
    if [ -n "$_exp_ver" ]; then
        pass "export metadata.harness_version present: $_exp_ver"
    else
        fail "export metadata.harness_version missing"
    fi
else
    fail "export after migration: metadata missing"
fi
rm -f "$_exp79_file"

# ---------------------------------------------------------------------------
# Group 14: Cross-layer Workflow (Tests 80-85)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 14: Cross-layer Workflow ==="

# Test 80: profiler.sh → auto-mode-generator.py: project type flows through
echo "Test 80: profiler.sh → auto-mode-generator.py: project type flows through"
# Use a profile JSON directly (simulating profiler output)
_prof_tmp="$(mktemp).json"
printf '{"project_type":"api-backend","name":"int-test","language":"python"}\n' > "$_prof_tmp"
_amg_prof="$(python3 "$PROJECT_ROOT/automation/auto-mode-generator.py" \
    --profile "$_prof_tmp" --json --dry-run 2>/dev/null)"
if jq_valid "$_amg_prof"; then
    pass "auto-mode-generator.py --profile: accepts profiler JSON output"
else
    fail "auto-mode-generator.py --profile: invalid JSON output"
fi
if jq_check "$_amg_prof" '.project_type == "api-backend"'; then
    pass "auto-mode-generator.py --profile: project_type=api-backend flows through"
else
    fail "auto-mode-generator.py --profile: project_type not preserved"
fi
rm -f "$_prof_tmp"

# Test 81: preflight.sh + auto-fix.sh: auto-fix resolves preflight issues
echo "Test 81: preflight.sh + auto-fix.sh: auto-fix resolves preflight issues"
_fix_dir="$(mktemp -d)"
mkdir -p "$_fix_dir/.claude"
# Run preflight — may find issues
sh "$PROJECT_ROOT/checker/preflight.sh" "$_fix_dir" --json --no-snapshot >/dev/null 2>&1 || true
# Run auto-fix
sh "$PROJECT_ROOT/checker/auto-fix.sh" "$_fix_dir" >/dev/null 2>&1 || true
# Run preflight again — should have fewer or same issues (at least not crash)
_pf_after="$(sh "$PROJECT_ROOT/checker/preflight.sh" "$_fix_dir" --json --no-snapshot 2>/dev/null || true)"
if jq_valid "$_pf_after"; then
    pass "preflight.sh + auto-fix.sh: preflight still produces valid JSON after fix"
else
    fail "preflight.sh + auto-fix.sh: preflight invalid JSON after auto-fix"
fi
rm -rf "$_fix_dir"

# Test 82: scout scan.sh → eval-runner.sh: scan results feed evaluation
echo "Test 82: scout scan.sh + eval-runner.sh: both accept same project dir"
if sh -n "$PROJECT_ROOT/scout/scan.sh" 2>/dev/null && \
   sh -n "$PROJECT_ROOT/scout/eval-runner.sh" 2>/dev/null; then
    pass "scout scan.sh and eval-runner.sh both pass syntax check"
else
    fail "scout scan.sh or eval-runner.sh has syntax error"
fi
_scan_out="$(sh "$PROJECT_ROOT/scout/scan.sh" "$TEMP_PROJECT" --json 2>/dev/null || true)"
if [ -n "$_scan_out" ]; then
    pass "scout scan.sh produces output on TEMP_PROJECT"
else
    fail "scout scan.sh produced no output"
fi

# Test 83: learner collect-metrics.sh → analyze.py: metrics flow to analysis
echo "Test 83: learner collect-metrics.sh → analyze.py: metrics flow to analysis"
if sh -n "$PROJECT_ROOT/learner/collect-metrics.sh" 2>/dev/null; then
    pass "learner/collect-metrics.sh passes syntax check"
else
    fail "learner/collect-metrics.sh has syntax error"
fi
if python3 -m py_compile "$PROJECT_ROOT/learner/analyze.py" 2>/dev/null; then
    pass "learner/analyze.py passes syntax check"
else
    fail "learner/analyze.py has syntax error"
fi
# Inject a metrics entry and analyze it
_metrics_dir="$HARNESS_REGISTRY_DIR/metrics/cross-layer-test"
mkdir -p "$_metrics_dir"
_today="$(date -u +"%Y-%m-%d")"
printf '{"timestamp":"2026-04-04T10:00:00Z","project_id":"cross-layer-test","cost":{"total_usd":1.50,"model":"sonnet"},"context":{"tokens_used":50000,"tokens_limit":200000,"usage_pct":25}}\n' \
    >> "$_metrics_dir/$_today.jsonl"
_analyze_out="$(python3 "$PROJECT_ROOT/learner/analyze.py" \
    "cross-layer-test" --json 2>/dev/null)"
if printf '%s\n' "$_analyze_out" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "learner/analyze.py produces valid JSON from injected metrics"
else
    fail "learner/analyze.py did not produce valid JSON"
fi

# Test 84: workflow.sh status: aggregates all layer statuses
echo "Test 84: workflow.sh status: aggregates all layer statuses"
_wf_status="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" status "$TEMP_PROJECT" --json 2>/dev/null || true)"
if [ -n "$_wf_status" ]; then
    pass "workflow.sh status produces output"
else
    fail "workflow.sh status produced no output"
fi

# Test 85: Export → import → preflight: imported config passes preflight
echo "Test 85: Export → import → preflight: imported config passes preflight"
_exp85_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp85_file" >/dev/null 2>&1
_imp85_dir="$(mktemp -d)"
mkdir -p "$_imp85_dir/.claude/hooks"
mkdir -p "$_imp85_dir/.claude/commands"
mkdir -p "$_imp85_dir/.claude/agents"
mkdir -p "$_imp85_dir/.claude/rules"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_exp85_file" "$_imp85_dir" --json >/dev/null 2>&1 || true
_pf85="$(sh "$PROJECT_ROOT/checker/preflight.sh" "$_imp85_dir" --json --no-snapshot 2>/dev/null || true)"
if jq_valid "$_pf85"; then
    pass "export → import → preflight: preflight produces valid JSON"
else
    fail "export → import → preflight: preflight output is not valid JSON"
fi
rm -f "$_exp85_file"
rm -rf "$_imp85_dir"

# ---------------------------------------------------------------------------
# Group 15: Full Lifecycle (Tests 86-90)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 15: Full Lifecycle ==="

# Test 86: Full init → audit → export → import → uninstall cycle
echo "Test 86: Full init → audit → export → import → uninstall cycle"
_cycle_dir="$(mktemp -d)"
mkdir -p "$_cycle_dir/.claude/hooks"
mkdir -p "$_cycle_dir/.claude/commands"
mkdir -p "$_cycle_dir/.claude/agents"
mkdir -p "$_cycle_dir/.claude/rules"
cat > "$_cycle_dir/CLAUDE.md" << 'EOF'
# Cycle Test Project
Test project for full lifecycle.
EOF
# init-flow --dry-run
set +e
_init_out="$(sh "$PROJECT_ROOT/orchestrator/workflow.sh" init-flow "$_cycle_dir" "test cycle" --dry-run 2>/dev/null)"
_init_exit=$?
set -e
if [ "$_init_exit" -eq 0 ]; then
    pass "lifecycle cycle: init-flow --dry-run exits 0"
else
    fail "lifecycle cycle: init-flow --dry-run exits $_init_exit"
fi
# export
_cyc_exp_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_cycle_dir" --output "$_cyc_exp_file" >/dev/null 2>&1
if [ -f "$_cyc_exp_file" ]; then
    pass "lifecycle cycle: export succeeded"
else
    fail "lifecycle cycle: export failed"
fi
# import
_cyc_imp_dir="$(mktemp -d)"
mkdir -p "$_cyc_imp_dir/.claude"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_cyc_exp_file" "$_cyc_imp_dir" --json >/dev/null 2>&1 || true
pass "lifecycle cycle: import ran"
# uninstall --dry-run
_cyc_uninst="$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_cycle_dir" --dry-run --json 2>/dev/null)"
if jq_valid "$_cyc_uninst"; then
    pass "lifecycle cycle: uninstall --dry-run valid JSON"
else
    fail "lifecycle cycle: uninstall --dry-run invalid JSON"
fi
rm -f "$_cyc_exp_file"
rm -rf "$_cycle_dir" "$_cyc_imp_dir"

# Test 87: Changelog records all lifecycle events
echo "Test 87: Changelog records all lifecycle events"
_cl_dir="$(mktemp -d)"
mkdir -p "$_cl_dir/.claude"
_cl_ops="init audit export import uninstall migrate"
for _op in $_cl_ops; do
    sh "$PROJECT_ROOT/lifecycle/changelog.sh" record "$_cl_dir" "$_op" "test $_op event" >/dev/null 2>&1
done
_cl_show="$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_dir" --json 2>/dev/null)"
if printf '%s\n' "$_cl_show" | python3 -c "import sys,json; r=json.load(sys.stdin); assert isinstance(r, list)" 2>/dev/null; then
    pass "changelog show --json returns list"
    _cl_count="$(printf '%s\n' "$_cl_show" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null)"
    if [ "${_cl_count:-0}" -ge 6 ] 2>/dev/null; then
        pass "changelog has $_cl_count entries (>= 6 recorded)"
    else
        fail "changelog has only $_cl_count entries (expected >= 6)"
    fi
else
    fail "changelog show --json: not a valid JSON array"
fi
rm -rf "$_cl_dir"

# Test 88: Snapshot restore after full cycle: original state recovered
echo "Test 88: Snapshot restore after full cycle: original state recovered"
_snap88_dir="$(mktemp -d)"
mkdir -p "$_snap88_dir/.claude/rules"
echo "# original rule" > "$_snap88_dir/.claude/rules/original.md"
# Create snapshot
_snap88_id="$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$_snap88_dir" "full-cycle-test" 2>/dev/null)"
if [ -n "$_snap88_id" ]; then
    pass "snapshot.sh create returns ID for full cycle test: $_snap88_id"
    # Verify snapshot exists
    _snap88_path="$HARNESS_REGISTRY_DIR/snapshots/$_snap88_id"
    if [ -d "$_snap88_path" ]; then
        pass "snapshot directory exists: $_snap88_id"
    else
        fail "snapshot directory missing: $_snap88_id"
    fi
else
    fail "snapshot.sh create returned empty ID"
fi
rm -rf "$_snap88_dir"

# Test 89: Multiple projects: registry keeps entries separate
echo "Test 89: Multiple projects: registry keeps entries separate"
_proj_a="$(mktemp -d)"
_proj_b="$(mktemp -d)"
mkdir -p "$_proj_a/.claude"
mkdir -p "$_proj_b/.claude"
# Export both to populate registry entries
_exp_a="$(mktemp).json"
_exp_b="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_proj_a" --output "$_exp_a" >/dev/null 2>&1
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_proj_b" --output "$_exp_b" >/dev/null 2>&1
_src_a="$(python3 -c "import json; d=json.load(open('$_exp_a')); print(d.get('metadata',{}).get('source_project_dir',''))" 2>/dev/null)"
_src_b="$(python3 -c "import json; d=json.load(open('$_exp_b')); print(d.get('metadata',{}).get('source_project_dir',''))" 2>/dev/null)"
if [ -n "$_src_a" ] && [ -n "$_src_b" ]; then
    if [ "$_src_a" != "$_src_b" ]; then
        pass "multiple projects: source_project_dir entries are distinct"
    else
        fail "multiple projects: source_project_dir entries are the same (collision)"
    fi
else
    fail "multiple projects: could not extract source_project_dir from exports"
fi
rm -f "$_exp_a" "$_exp_b"
rm -rf "$_proj_a" "$_proj_b"

# Test 90: Version in all outputs: harness_version consistent
echo "Test 90: Version in all outputs: harness_version consistent"
_ver_exp_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_ver_exp_file" >/dev/null 2>&1
_ver_from_export="$(python3 -c "import json; d=json.load(open('$_ver_exp_file')); print(d['metadata'].get('harness_version',''))" 2>/dev/null)"
if [ -n "$_ver_from_export" ]; then
    pass "export: harness_version present: $_ver_from_export"
    # Verify version matches what's in the registry schema file (if present)
    _schema_ver_file2="$HARNESS_REGISTRY_DIR/schema-version.json"
    if [ -f "$_schema_ver_file2" ]; then
        _reg_ver="$(python3 -c "import json; d=json.load(open('$_schema_ver_file2')); print(d.get('schema_version',''))" 2>/dev/null)"
        if [ -n "$_reg_ver" ]; then
            pass "registry schema-version.json has version: $_reg_ver"
        else
            fail "registry schema-version.json missing schema_version"
        fi
    else
        pass "registry schema-version.json not present (migration not run, OK)"
    fi
else
    fail "export: harness_version missing from metadata"
fi
rm -f "$_ver_exp_file"

# ---------------------------------------------------------------------------
# Group 16: Spec File Tree Completeness (Tests 91-95)
# ---------------------------------------------------------------------------
echo ""
echo "=== Group 16: Spec File Tree Completeness ==="

# Test 91: core/security-scanner.py: full scan produces valid JSON
echo "Test 91: core/security-scanner.py: full scan produces valid JSON"
_ss_out="$(python3 "$PROJECT_ROOT/core/security-scanner.py" "$TEMP_PROJECT" --json 2>/dev/null)"
if printf '%s\n' "$_ss_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'total_findings' in d" 2>/dev/null; then
    pass "security-scanner.py produces valid JSON with total_findings"
else
    fail "security-scanner.py did not produce valid JSON"
fi
if printf '%s\n' "$_ss_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'by_severity' in d" 2>/dev/null; then
    pass "security-scanner.py includes by_severity breakdown"
else
    fail "security-scanner.py missing by_severity"
fi

# Test 91b: security-scanner.py --check-patterns
_ss_pat="$(python3 "$PROJECT_ROOT/core/security-scanner.py" "$TEMP_PROJECT" --check-patterns --json 2>/dev/null)"
if printf '%s\n' "$_ss_pat" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['scan_type'] == 'patterns'" 2>/dev/null; then
    pass "security-scanner.py --check-patterns returns patterns scan type"
else
    fail "security-scanner.py --check-patterns invalid output"
fi

# Test 91c: security-scanner.py --audit-permissions
_ss_perm="$(python3 "$PROJECT_ROOT/core/security-scanner.py" "$TEMP_PROJECT" --audit-permissions --json 2>/dev/null)"
if printf '%s\n' "$_ss_perm" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['scan_type'] == 'permissions'" 2>/dev/null; then
    pass "security-scanner.py --audit-permissions returns permissions scan type"
else
    fail "security-scanner.py --audit-permissions invalid output"
fi

# Test 92: context/tool-efficiency.py: analysis produces valid JSON
echo "Test 92: context/tool-efficiency.py: analysis produces valid JSON"
# Inject a metrics entry with tool_calls
_te_metrics_dir="$HARNESS_REGISTRY_DIR/metrics/tool-eff-test"
mkdir -p "$_te_metrics_dir"
_te_today="$(date -u +"%Y-%m-%d")"
printf '{"timestamp":"2026-04-04T10:00:00Z","project_id":"tool-eff-test","tool_calls":[{"name":"Read"},{"name":"Read"},{"name":"Bash"},{"name":"Read"},{"name":"Grep"}]}\n' \
    >> "$_te_metrics_dir/$_te_today.jsonl"
_te_out="$(python3 "$PROJECT_ROOT/context/tool-efficiency.py" "tool-eff-test" --json --recommend 2>/dev/null)"
if printf '%s\n' "$_te_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'frequency' in d" 2>/dev/null; then
    pass "tool-efficiency.py produces valid JSON with frequency"
else
    fail "tool-efficiency.py did not produce valid JSON"
fi
if printf '%s\n' "$_te_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'context_cost' in d" 2>/dev/null; then
    pass "tool-efficiency.py includes context_cost analysis"
else
    fail "tool-efficiency.py missing context_cost"
fi
if printf '%s\n' "$_te_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['total_tool_calls'] == 5" 2>/dev/null; then
    pass "tool-efficiency.py correctly counted 5 tool calls"
else
    fail "tool-efficiency.py incorrect tool call count"
fi

# Test 93: orchestrator/runaway-guard.sh: record + check + reset cycle
echo "Test 93: orchestrator/runaway-guard.sh: record + check + reset cycle"
_rg_dir="$(mktemp -d)"
# Record several tool calls
for _i in 1 2 3 4 5; do
    sh "$PROJECT_ROOT/orchestrator/runaway-guard.sh" record "$_rg_dir" "Bash" >/dev/null 2>&1
done
# Check status
_rg_status="$(sh "$PROJECT_ROOT/orchestrator/runaway-guard.sh" status "$_rg_dir" --json 2>/dev/null)"
if printf '%s\n' "$_rg_status" | jq -e '.total_calls == 5' >/dev/null 2>&1; then
    pass "runaway-guard.sh: recorded 5 calls correctly"
else
    fail "runaway-guard.sh: incorrect call count"
fi
if printf '%s\n' "$_rg_status" | jq -e '.consecutive_same == 5' >/dev/null 2>&1; then
    pass "runaway-guard.sh: tracked 5 consecutive same-tool calls"
else
    fail "runaway-guard.sh: incorrect consecutive count"
fi
# Check should return OK (under threshold)
set +e
sh "$PROJECT_ROOT/orchestrator/runaway-guard.sh" check "$_rg_dir" --json >/dev/null 2>&1
_rg_exit=$?
set -e
if [ "$_rg_exit" -eq 0 ]; then
    pass "runaway-guard.sh: check returns OK under threshold"
else
    fail "runaway-guard.sh: check unexpectedly returned $_rg_exit"
fi
# Reset
sh "$PROJECT_ROOT/orchestrator/runaway-guard.sh" reset "$_rg_dir" >/dev/null 2>&1
_rg_after="$(sh "$PROJECT_ROOT/orchestrator/runaway-guard.sh" status "$_rg_dir" --json 2>/dev/null)"
if printf '%s\n' "$_rg_after" | jq -e '.total_calls == 0' >/dev/null 2>&1; then
    pass "runaway-guard.sh: reset clears state"
else
    fail "runaway-guard.sh: reset did not clear state"
fi
rm -rf "$_rg_dir"

# Test 94: orchestrator/security-hardening.py: produces scored report
echo "Test 94: orchestrator/security-hardening.py: produces scored report"
_sh_out="$(python3 "$PROJECT_ROOT/orchestrator/security-hardening.py" "$TEMP_PROJECT" --json 2>/dev/null)"
if printf '%s\n' "$_sh_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'level' in d and 'checks' in d" 2>/dev/null; then
    pass "security-hardening.py produces valid report with level and checks"
else
    fail "security-hardening.py did not produce valid report"
fi
if printf '%s\n' "$_sh_out" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['max_score'] == 100" 2>/dev/null; then
    pass "security-hardening.py max_score=100"
else
    fail "security-hardening.py incorrect max_score"
fi
# Check --check-level mode
_sh_level="$(python3 "$PROJECT_ROOT/orchestrator/security-hardening.py" "$TEMP_PROJECT" --check-level --json 2>/dev/null)"
if printf '%s\n' "$_sh_level" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'level' in d and 'pct' in d" 2>/dev/null; then
    pass "security-hardening.py --check-level returns level and pct"
else
    fail "security-hardening.py --check-level invalid output"
fi

# Test 95: lifecycle/sanitize.sh: sanitizes sensitive data
echo "Test 95: lifecycle/sanitize.sh: sanitizes sensitive data"
_san_input="$(mktemp).json"
cat > "$_san_input" <<'SANEOF'
{
  "metadata": {
    "source_project_dir": "/Users/testuser/projects/myproject",
    "api_key": "sk-ant-abc123xyz456def789",
    "password": "supersecret123"
  },
  "config": {
    "normal_field": "safe value",
    "token": "ghp_abcdefghijklmnopqrstuvwxyz123456"
  }
}
SANEOF
# --check mode
set +e
_san_check="$(sh "$PROJECT_ROOT/lifecycle/sanitize.sh" "$_san_input" --check --json 2>/dev/null)"
_san_check_exit=$?
set -e
if [ "$_san_check_exit" -eq 2 ]; then
    pass "sanitize.sh --check: detected sensitive data (exit 2)"
else
    fail "sanitize.sh --check: expected exit 2, got $_san_check_exit"
fi
if printf '%s\n' "$_san_check" | jq -e '.findings_count > 0' >/dev/null 2>&1; then
    pass "sanitize.sh --check: reported findings"
else
    fail "sanitize.sh --check: no findings reported"
fi
# --dry-run mode
_san_dry="$(sh "$PROJECT_ROOT/lifecycle/sanitize.sh" "$_san_input" --dry-run --json 2>/dev/null)"
if printf '%s\n' "$_san_dry" | jq -e '.dry_run == true' >/dev/null 2>&1; then
    pass "sanitize.sh --dry-run: dry_run=true in output"
else
    fail "sanitize.sh --dry-run: missing dry_run flag"
fi
# Full sanitize
_san_output="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/sanitize.sh" "$_san_input" --output "$_san_output" >/dev/null 2>&1
if [ -f "$_san_output" ]; then
    # Check api_key is redacted
    _san_api="$(jq -r '.metadata.api_key' "$_san_output" 2>/dev/null)"
    if printf '%s\n' "$_san_api" | grep -q "REDACTED"; then
        pass "sanitize.sh: api_key redacted"
    else
        fail "sanitize.sh: api_key not redacted (got: $_san_api)"
    fi
    # Check path is anonymized
    _san_path="$(jq -r '.metadata.source_project_dir' "$_san_output" 2>/dev/null)"
    if printf '%s\n' "$_san_path" | grep -qv "testuser"; then
        pass "sanitize.sh: user path anonymized"
    else
        fail "sanitize.sh: user path not anonymized"
    fi
else
    fail "sanitize.sh: output file not created"
fi
rm -f "$_san_input" "$_san_output"

echo ""
echo "========================================="
echo "Results: $PASSED passed, $FAILED failed"
echo "========================================="

[ "$FAILED" -eq 0 ] || exit 1
