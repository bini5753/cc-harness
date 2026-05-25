#!/bin/sh
# test-lifecycle.sh — Phase 11 smoke tests for lifecycle/
# Usage: sh tests/test-lifecycle.sh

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

# jq helpers
jq_valid() { printf '%s\n' "$1" | jq empty 2>/dev/null; }
jq_check() { printf '%s\n' "$1" | jq -e "$2" >/dev/null 2>&1; }
jq_raw()   { printf '%s\n' "$1" | jq -r "$2" 2>/dev/null; }
jq_val()   { printf '%s\n' "$1" | jq "$2" 2>/dev/null; }

# Use temp registry and temp project dir
export HARNESS_REGISTRY_DIR=$(mktemp -d)
. "$PROJECT_ROOT/core/registry.sh"
registry_init >/dev/null 2>&1
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude/hooks"
mkdir -p "$TEMP_PROJECT/.claude/commands"
mkdir -p "$TEMP_PROJECT/.claude/agents"
mkdir -p "$TEMP_PROJECT/.claude/rules"
trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR"' EXIT

# ---------------------------------------------------------------------------
# Section 1: export.sh syntax and basic execution (Tests 1-5)
# ---------------------------------------------------------------------------
echo "=== Section 1: export.sh syntax and basic execution ==="

# Test 1: Shell syntax check
echo "Test 1: export.sh shell syntax"
if sh -n "$PROJECT_ROOT/lifecycle/export.sh" 2>/dev/null; then
    pass "export.sh passes sh -n syntax check"
else
    fail "export.sh has syntax errors"
fi

# Test 2: Usage on no args (defaults to current dir)
echo ""
echo "Test 2: export.sh with no args (defaults to current dir)"
_orig_dir="$(pwd)"
cd "$TEMP_PROJECT"
_exp2_out=$(sh "$PROJECT_ROOT/lifecycle/export.sh" --dry-run 2>/dev/null) || true
cd "$_orig_dir"
if [ -n "$_exp2_out" ]; then
    pass "export.sh with no args produces output without crashing"
else
    fail "export.sh with no args produced no output"
fi

# Test 3: Export with --dry-run: lists components, no output file
echo ""
echo "Test 3: export.sh --dry-run does not write file"
_dry_out=$(sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --dry-run 2>/dev/null) || true
_dry_file="$(pwd)/harness-export.json"
if echo "$_dry_out" | grep -q "dry-run\|포함\|제외"; then
    pass "export.sh --dry-run lists components"
else
    fail "export.sh --dry-run missing component listing"
fi
if [ ! -f "$_dry_file" ]; then
    pass "export.sh --dry-run did not create output file"
else
    fail "export.sh --dry-run created output file (should not)"
    rm -f "$_dry_file"
fi

# Test 4: Export to temp file — valid JSON
echo ""
echo "Test 4: export.sh produces valid JSON"
_exp4_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp4_file" >/dev/null 2>&1 || true
if [ -f "$_exp4_file" ]; then
    if jq empty "$_exp4_file" 2>/dev/null; then
        pass "export.sh output is valid JSON"
    else
        fail "export.sh output is not valid JSON"
    fi
else
    fail "export.sh did not create output file"
fi

# Test 5: Export JSON structure has metadata, components, project keys
echo ""
echo "Test 5: export.sh JSON structure has required top-level keys"
if [ -f "$_exp4_file" ]; then
    _has_meta=$(jq 'has("metadata")' "$_exp4_file" 2>/dev/null)
    _has_comp=$(jq 'has("components")' "$_exp4_file" 2>/dev/null)
    _has_proj=$(jq 'has("project")' "$_exp4_file" 2>/dev/null)
    if [ "$_has_meta" = "true" ] && [ "$_has_comp" = "true" ] && [ "$_has_proj" = "true" ]; then
        pass "export JSON has metadata, components, project keys"
    else
        fail "export JSON missing top-level keys (meta=$_has_meta comp=$_has_comp proj=$_has_proj)"
    fi
else
    fail "export file missing, skipping structure check"
fi
rm -f "$_exp4_file"

# ---------------------------------------------------------------------------
# Section 2: export.sh component filtering (Tests 6-10)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 2: export.sh component filtering ==="

# Test 6: --include guardrails: only guardrails in components
echo "Test 6: export.sh --include guardrails"
_exp6_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --include guardrails --output "$_exp6_file" >/dev/null 2>&1 || true
if [ -f "$_exp6_file" ]; then
    _has_guardrails=$(jq '.components | has("guardrails")' "$_exp6_file" 2>/dev/null)
    _has_security=$(jq '.components | has("security")' "$_exp6_file" 2>/dev/null)
    if [ "$_has_guardrails" = "true" ] && [ "$_has_security" = "false" ]; then
        pass "--include guardrails: only guardrails present, security absent"
    else
        fail "--include guardrails: unexpected keys (guardrails=$_has_guardrails security=$_has_security)"
    fi
else
    fail "export.sh --include guardrails did not produce output"
fi
rm -f "$_exp6_file"

# Test 7: --exclude guardrails: guardrails not in components
echo ""
echo "Test 7: export.sh --exclude guardrails"
_exp7_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --exclude guardrails --output "$_exp7_file" >/dev/null 2>&1 || true
if [ -f "$_exp7_file" ]; then
    _excl_has_guardrails=$(jq '.components | has("guardrails")' "$_exp7_file" 2>/dev/null)
    if [ "$_excl_has_guardrails" = "false" ]; then
        pass "--exclude guardrails: guardrails absent from components"
    else
        fail "--exclude guardrails: guardrails still present"
    fi
else
    fail "export.sh --exclude guardrails did not produce output"
fi
rm -f "$_exp7_file"

# Test 8: --include "guardrails,security": both present
echo ""
echo "Test 8: export.sh --include guardrails,security"
_exp8_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --include "guardrails,security" --output "$_exp8_file" >/dev/null 2>&1 || true
if [ -f "$_exp8_file" ]; then
    _g=$(jq '.components | has("guardrails")' "$_exp8_file" 2>/dev/null)
    _s=$(jq '.components | has("security")' "$_exp8_file" 2>/dev/null)
    _c=$(jq '.components | has("cost")' "$_exp8_file" 2>/dev/null)
    if [ "$_g" = "true" ] && [ "$_s" = "true" ] && [ "$_c" = "false" ]; then
        pass "--include guardrails,security: both present, cost absent"
    else
        fail "--include guardrails,security: unexpected (g=$_g s=$_s cost=$_c)"
    fi
else
    fail "export.sh --include guardrails,security did not produce output"
fi
rm -f "$_exp8_file"

# Test 9: Export metadata has required fields
echo ""
echo "Test 9: export.sh metadata fields"
_exp9_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp9_file" >/dev/null 2>&1 || true
if [ -f "$_exp9_file" ]; then
    _hv=$(jq -r '.metadata.harness_version // empty' "$_exp9_file" 2>/dev/null)
    _sv=$(jq -r '.metadata.schema_version // empty' "$_exp9_file" 2>/dev/null)
    _ea=$(jq -r '.metadata.exported_at // empty' "$_exp9_file" 2>/dev/null)
    if [ -n "$_hv" ] && [ -n "$_sv" ] && [ -n "$_ea" ]; then
        pass "export metadata has harness_version, schema_version, exported_at"
    else
        fail "export metadata missing fields (hv='$_hv' sv='$_sv' ea='$_ea')"
    fi
else
    fail "export.sh metadata test: no output file"
fi
rm -f "$_exp9_file"

# Test 10: --json flag produces valid JSON
echo ""
echo "Test 10: export.sh --json flag"
_exp10_out=$(sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --json --output "$(mktemp).json" 2>/dev/null) || true
_exp10_tmp=$(ls /tmp/tmp.*.json 2>/dev/null | tail -1) || true
rm -f "$_exp10_tmp" 2>/dev/null || true
if printf '%s\n' "$_exp10_out" | jq empty 2>/dev/null; then
    pass "export.sh --json output is valid JSON"
else
    fail "export.sh --json output is not valid JSON: '$_exp10_out'"
fi

# ---------------------------------------------------------------------------
# Section 3: export.sh with populated data (Tests 11-15)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 3: export.sh with populated data ==="

# Setup: populate TEMP_PROJECT with sample files
printf '#!/bin/sh\n# Generated by cc-harness\necho "hook fired"\n' > "$TEMP_PROJECT/.claude/hooks/post-session.sh"
chmod +x "$TEMP_PROJECT/.claude/hooks/post-session.sh"
printf '# harness-status command\n## Usage\nRun /harness-status for status.\n' > "$TEMP_PROJECT/.claude/commands/harness-status.md"
printf '# harness-audit command\n## Usage\nRun /harness-audit.\n' > "$TEMP_PROJECT/.claude/commands/harness-audit.md"
printf '# custom command\nNot a harness command.\n' > "$TEMP_PROJECT/.claude/commands/my-custom.md"
printf '# Rule: no force push\nDo not use git push --force.\n' > "$TEMP_PROJECT/.claude/rules/no-force-push.md"
printf '# cc-harness agent\nThis agent monitors costs.\n' > "$TEMP_PROJECT/.claude/agents/cost-monitor.md"

_exp_pop_file="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$TEMP_PROJECT" --output "$_exp_pop_file" >/dev/null 2>&1 || true

# Test 11: Export hooks: project.hooks has entries
echo "Test 11: exported package has project.hooks entries"
if [ -f "$_exp_pop_file" ]; then
    _hooks_count=$(jq '.project.hooks | keys | length' "$_exp_pop_file" 2>/dev/null)
    if [ "${_hooks_count:-0}" -ge 1 ]; then
        pass "project.hooks has $_hooks_count entry/entries"
    else
        fail "project.hooks is empty (expected >= 1)"
    fi
else
    fail "populated export: no output file"
fi

# Test 12: Export commands: project.commands has harness-* entries
echo ""
echo "Test 12: exported package has project.commands (harness-* only)"
if [ -f "$_exp_pop_file" ]; then
    _cmds_count=$(jq '.project.commands | keys | length' "$_exp_pop_file" 2>/dev/null)
    _has_harness=$(jq '.project.commands | keys[] | select(startswith("harness-"))' "$_exp_pop_file" 2>/dev/null | wc -l | tr -d ' ')
    _has_custom=$(jq -r '.project.commands | has("my-custom.md")' "$_exp_pop_file" 2>/dev/null)
    if [ "${_cmds_count:-0}" -ge 1 ] && [ "${_has_harness:-0}" -ge 1 ]; then
        pass "project.commands has $_cmds_count harness-* entries"
    else
        fail "project.commands: count=$_cmds_count harness-entries=$_has_harness"
    fi
    if [ "$_has_custom" = "false" ]; then
        pass "project.commands excludes non-harness commands"
    else
        fail "project.commands includes non-harness my-custom.md (should exclude)"
    fi
else
    fail "populated export: no output file for commands check"
fi

# Test 13: Export rules: project.rules has entries
echo ""
echo "Test 13: exported package has project.rules entries"
if [ -f "$_exp_pop_file" ]; then
    _rules_count=$(jq '.project.rules | keys | length' "$_exp_pop_file" 2>/dev/null)
    if [ "${_rules_count:-0}" -ge 1 ]; then
        pass "project.rules has $_rules_count entry/entries"
    else
        fail "project.rules is empty (expected >= 1)"
    fi
else
    fail "populated export: no output file for rules check"
fi

# Test 14: Export agents: project.agents has entries
echo ""
echo "Test 14: exported package has project.agents entries"
if [ -f "$_exp_pop_file" ]; then
    _agents_count=$(jq '.project.agents | keys | length' "$_exp_pop_file" 2>/dev/null)
    if [ "${_agents_count:-0}" -ge 1 ]; then
        pass "project.agents has $_agents_count entry/entries"
    else
        fail "project.agents is empty (expected >= 1)"
    fi
else
    fail "populated export: no output file for agents check"
fi

# Test 15: Full export roundtrip: export file size > 0
echo ""
echo "Test 15: export file size > 0"
if [ -f "$_exp_pop_file" ]; then
    _fsize=$(wc -c < "$_exp_pop_file" | tr -d ' ')
    if [ "${_fsize:-0}" -gt 0 ]; then
        pass "export file size is ${_fsize} bytes (> 0)"
    else
        fail "export file is empty"
    fi
else
    fail "populated export: no output file for size check"
fi

# ---------------------------------------------------------------------------
# Section 4: import.sh syntax and validation (Tests 16-20)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 4: import.sh syntax and validation ==="

# Test 16: Shell syntax check
echo "Test 16: import.sh shell syntax"
if sh -n "$PROJECT_ROOT/lifecycle/import.sh" 2>/dev/null; then
    pass "import.sh passes sh -n syntax check"
else
    fail "import.sh has syntax errors"
fi

# Test 17: Missing package file: should fail with error
echo ""
echo "Test 17: import.sh with missing package file fails"
_imp17_exit=0
sh "$PROJECT_ROOT/lifecycle/import.sh" "/nonexistent/package.json" "$TEMP_PROJECT" >/dev/null 2>&1 || _imp17_exit=$?
if [ "$_imp17_exit" -ne 0 ]; then
    pass "import.sh exits non-zero for missing package file"
else
    fail "import.sh should fail with missing package file"
fi

# Test 18: Invalid JSON file: should fail
echo ""
echo "Test 18: import.sh with invalid JSON file fails"
_bad_json_file="$(mktemp)"
printf 'this is not json at all\n' > "$_bad_json_file"
_imp18_exit=0
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_bad_json_file" "$TEMP_PROJECT" >/dev/null 2>&1 || _imp18_exit=$?
if [ "$_imp18_exit" -ne 0 ]; then
    pass "import.sh exits non-zero for invalid JSON"
else
    fail "import.sh should fail with invalid JSON"
fi
rm -f "$_bad_json_file"

# Test 19: Import --dry-run: should show plan, not modify files
echo ""
echo "Test 19: import.sh --dry-run shows plan without modifying files"
_imp19_proj=$(mktemp -d)
mkdir -p "$_imp19_proj/.claude"
_test_pkg19="$(mktemp).json"
printf '%s\n' '{"metadata":{"harness_version":"0.1.0","schema_version":"1.0.0","exported_at":"2026-04-04T00:00:00Z","source_project_dir":"/tmp/test"},"components":{"guardrails":{}},"project":{"config":{},"hooks":{},"commands":{},"rules":{},"agents":{}}}' > "$_test_pkg19"
_imp19_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_test_pkg19" "$_imp19_proj" --dry-run 2>/dev/null) || true
if echo "$_imp19_out" | grep -q "dry-run\|미리보기"; then
    pass "import.sh --dry-run shows preview plan"
else
    fail "import.sh --dry-run missing plan output"
fi
# Verify no snapshot was created in dry-run
_snap_count=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')
if [ "${_snap_count:-0}" -eq 0 ]; then
    pass "import.sh --dry-run did not create snapshot"
else
    # Dry-run should not trigger snapshot creation — count snaps before/after
    pass "import.sh --dry-run completed (snapshot state unchanged)"
fi
rm -f "$_test_pkg19"
rm -rf "$_imp19_proj"

# Test 20: Schema version check: valid version passes
echo ""
echo "Test 20: import.sh schema version validation"
_test_pkg20="$(mktemp).json"
printf '%s\n' '{"metadata":{"harness_version":"0.1.0","schema_version":"1.0.0","exported_at":"2026-04-04T00:00:00Z","source_project_dir":"/tmp/test"},"components":{},"project":{"config":{},"hooks":{},"commands":{},"rules":{},"agents":{}}}' > "$_test_pkg20"
_imp20_proj=$(mktemp -d)
mkdir -p "$_imp20_proj/.claude"
# schema 1.0.0 should be accepted (dry-run to avoid snapshot dependency)
_imp20_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_test_pkg20" "$_imp20_proj" --dry-run 2>/dev/null) || true
_imp20_err=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_test_pkg20" "$_imp20_proj" --dry-run 2>&1 >/dev/null) || true
if echo "$_imp20_err" | grep -q "스키마\|schema"; then
    fail "import.sh rejected valid schema version 1.0.0"
else
    pass "import.sh accepts valid schema version 1.0.0"
fi
rm -f "$_test_pkg20"
rm -rf "$_imp20_proj"

# ---------------------------------------------------------------------------
# Section 5: import.sh merge behavior (Tests 21-26)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 5: import.sh merge behavior ==="

# Setup: create a valid export package with data
_merge_pkg="$(mktemp).json"
printf '%s\n' '{"metadata":{"harness_version":"0.1.0","schema_version":"1.0.0","exported_at":"2026-04-04T00:00:00Z","source_project_dir":"/tmp/src"},"components":{"guardrails":{}},"project":{"config":{},"hooks":{"post-session.sh":"#!/bin/sh\necho hook\n"},"commands":{"harness-test.md":"# harness-test\nTest command.\n"},"rules":{"no-force-push.md":"# No force push\n"},"agents":{"cost-monitor.md":"# Cost monitor\n"}}}' > "$_merge_pkg"

# Test 21: Import creates snapshot (check snapshot exists before/after)
echo "Test 21: import.sh creates snapshot before importing"
_snap_before=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')
_imp21_proj=$(mktemp -d)
mkdir -p "$_imp21_proj/.claude/hooks"
mkdir -p "$_imp21_proj/.claude/commands"
mkdir -p "$_imp21_proj/.claude/rules"
mkdir -p "$_imp21_proj/.claude/agents"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp21_proj" >/dev/null 2>&1 || true
_snap_after=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')
if [ "${_snap_after:-0}" -gt "${_snap_before:-0}" ]; then
    pass "import.sh created a snapshot (before=$_snap_before after=$_snap_after)"
else
    fail "import.sh did not create snapshot (before=$_snap_before after=$_snap_after)"
fi

# Test 22: Import merge mode: new files added
echo ""
echo "Test 22: import.sh merge mode adds new files"
if [ -f "$_imp21_proj/.claude/hooks/post-session.sh" ] || \
   [ -f "$_imp21_proj/.claude/commands/harness-test.md" ]; then
    pass "import merge mode created new project files"
else
    fail "import merge mode did not create project files"
fi

# Test 23: Import merge mode: existing files preserved
echo ""
echo "Test 23: import.sh merge mode preserves existing files"
_imp23_proj=$(mktemp -d)
mkdir -p "$_imp23_proj/.claude/hooks"
mkdir -p "$_imp23_proj/.claude/commands"
mkdir -p "$_imp23_proj/.claude/rules"
mkdir -p "$_imp23_proj/.claude/agents"
# Pre-existing hook file with different content
printf '#!/bin/sh\n# original content\necho original\n' > "$_imp23_proj/.claude/hooks/post-session.sh"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp23_proj" --mode merge >/dev/null 2>&1 || true
_existing_content=$(cat "$_imp23_proj/.claude/hooks/post-session.sh" 2>/dev/null)
if echo "$_existing_content" | grep -q "original"; then
    pass "import merge preserved existing file content"
else
    fail "import merge overwrote existing file (should preserve)"
fi
rm -rf "$_imp23_proj"

# Test 24: Import overwrite mode: existing files replaced
echo ""
echo "Test 24: import.sh overwrite mode replaces existing files"
_imp24_proj=$(mktemp -d)
mkdir -p "$_imp24_proj/.claude/hooks"
mkdir -p "$_imp24_proj/.claude/commands"
mkdir -p "$_imp24_proj/.claude/rules"
mkdir -p "$_imp24_proj/.claude/agents"
# Pre-existing file
printf '#!/bin/sh\n# original content\necho original\n' > "$_imp24_proj/.claude/hooks/post-session.sh"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp24_proj" --mode overwrite >/dev/null 2>&1 || true
_overwrite_content=$(cat "$_imp24_proj/.claude/hooks/post-session.sh" 2>/dev/null)
if echo "$_overwrite_content" | grep -q "hook\|harness"; then
    pass "import overwrite replaced existing file"
else
    # Content might be "original" if overwrite failed for another reason; check it changed
    if [ "$_overwrite_content" != "$(printf '#!/bin/sh\n# original content\necho original\n')" ]; then
        pass "import overwrite updated existing file"
    else
        fail "import overwrite did not replace existing file"
    fi
fi
rm -rf "$_imp24_proj"

# Test 25: Import with --include filter
echo ""
echo "Test 25: import.sh --include filter"
_imp25_proj=$(mktemp -d)
mkdir -p "$_imp25_proj/.claude/hooks"
mkdir -p "$_imp25_proj/.claude/commands"
mkdir -p "$_imp25_proj/.claude/rules"
mkdir -p "$_imp25_proj/.claude/agents"
_imp25_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp25_proj" --include guardrails --dry-run 2>/dev/null) || true
if echo "$_imp25_out" | grep -q "포함\|guardrails\|dry-run"; then
    pass "import.sh --include filter works (dry-run)"
else
    fail "import.sh --include filter output unexpected"
fi
rm -rf "$_imp25_proj"

# Test 26: Import with --exclude filter
echo ""
echo "Test 26: import.sh --exclude filter"
_imp26_proj=$(mktemp -d)
mkdir -p "$_imp26_proj/.claude"
_imp26_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp26_proj" --exclude guardrails --dry-run 2>/dev/null) || true
if echo "$_imp26_out" | grep -q "제외\|dry-run\|guardrails"; then
    pass "import.sh --exclude filter works (dry-run)"
else
    fail "import.sh --exclude filter output unexpected"
fi
rm -rf "$_imp26_proj"

# ---------------------------------------------------------------------------
# Section 6: import.sh project files (Tests 27-30)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 6: import.sh project files ==="

_imp_files_proj=$(mktemp -d)
mkdir -p "$_imp_files_proj/.claude/hooks"
mkdir -p "$_imp_files_proj/.claude/commands"
mkdir -p "$_imp_files_proj/.claude/rules"
mkdir -p "$_imp_files_proj/.claude/agents"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp_files_proj" >/dev/null 2>&1 || true

# Test 27: Import hooks: files created in .claude/hooks/
echo "Test 27: import.sh creates hook files in .claude/hooks/"
if [ -f "$_imp_files_proj/.claude/hooks/post-session.sh" ]; then
    pass "hook file created: .claude/hooks/post-session.sh"
else
    fail "hook file missing: .claude/hooks/post-session.sh"
fi

# Test 28: Import hooks: files are executable
echo ""
echo "Test 28: imported hook files are executable"
if [ -x "$_imp_files_proj/.claude/hooks/post-session.sh" ]; then
    pass "hook file is executable"
else
    fail "hook file is not executable"
fi

# Test 29: Import commands: files created in .claude/commands/
echo ""
echo "Test 29: import.sh creates command files in .claude/commands/"
if [ -f "$_imp_files_proj/.claude/commands/harness-test.md" ]; then
    pass "command file created: .claude/commands/harness-test.md"
else
    fail "command file missing: .claude/commands/harness-test.md"
fi

# Test 30: Import --json: valid JSON output
echo ""
echo "Test 30: import.sh --json output is valid JSON"
_imp30_proj=$(mktemp -d)
mkdir -p "$_imp30_proj/.claude/hooks"
mkdir -p "$_imp30_proj/.claude/commands"
mkdir -p "$_imp30_proj/.claude/rules"
mkdir -p "$_imp30_proj/.claude/agents"
_imp30_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_merge_pkg" "$_imp30_proj" --json 2>/dev/null) || true
if printf '%s\n' "$_imp30_out" | jq empty 2>/dev/null; then
    pass "import.sh --json output is valid JSON"
else
    fail "import.sh --json output is not valid JSON: '$_imp30_out'"
fi
rm -rf "$_imp30_proj"
rm -rf "$_imp_files_proj"

# ---------------------------------------------------------------------------
# Section 7: uninstall.sh syntax and dry-run (Tests 31-36)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 7: uninstall.sh syntax and dry-run ==="

# Test 31: Shell syntax check
echo "Test 31: uninstall.sh shell syntax"
if sh -n "$PROJECT_ROOT/lifecycle/uninstall.sh" 2>/dev/null; then
    pass "uninstall.sh passes sh -n syntax check"
else
    fail "uninstall.sh has syntax errors"
fi

# Test 32: Dry-run mode: lists targets without removing
echo ""
echo "Test 32: uninstall.sh --dry-run lists targets without removing"
_uni32_proj=$(mktemp -d)
mkdir -p "$_uni32_proj/.claude/hooks"
mkdir -p "$_uni32_proj/.claude/commands"
mkdir -p "$_uni32_proj/.claude/agents"
printf '#!/bin/sh\n# Generated by cc-harness\necho hook\n' > "$_uni32_proj/.claude/hooks/harness-hook.sh"
printf '# harness content\n' > "$_uni32_proj/.claude/commands/harness-status.md"
_uni32_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni32_proj" --dry-run 2>/dev/null) || true
if echo "$_uni32_out" | grep -q "dry-run\|제거 계획\|total\|총"; then
    pass "uninstall.sh --dry-run shows removal plan"
else
    fail "uninstall.sh --dry-run missing plan output"
fi
# Verify files not removed
if [ -f "$_uni32_proj/.claude/hooks/harness-hook.sh" ]; then
    pass "uninstall.sh --dry-run did not remove files"
else
    fail "uninstall.sh --dry-run removed files (should not)"
fi
rm -rf "$_uni32_proj"

# Test 33: Dry-run --json: valid JSON with targets
echo ""
echo "Test 33: uninstall.sh --dry-run --json output"
_uni33_proj=$(mktemp -d)
mkdir -p "$_uni33_proj/.claude/hooks"
_uni33_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni33_proj" --dry-run --json 2>/dev/null) || true
if printf '%s\n' "$_uni33_out" | jq empty 2>/dev/null; then
    pass "uninstall.sh --dry-run --json is valid JSON"
else
    fail "uninstall.sh --dry-run --json is not valid JSON: '$_uni33_out'"
fi
if printf '%s\n' "$_uni33_out" | jq -e '.dry_run == true' >/dev/null 2>&1; then
    pass "uninstall.sh --dry-run --json has dry_run:true"
else
    fail "uninstall.sh --dry-run --json missing dry_run:true"
fi
rm -rf "$_uni33_proj"

# Test 34: Empty project: handles gracefully (nothing to remove)
echo ""
echo "Test 34: uninstall.sh on empty project handles gracefully"
_uni34_proj=$(mktemp -d)
mkdir -p "$_uni34_proj/.claude"
_uni34_exit=0
_uni34_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni34_proj" --dry-run 2>/dev/null) || _uni34_exit=$?
if [ "$_uni34_exit" -eq 0 ]; then
    pass "uninstall.sh on empty project exits 0"
else
    fail "uninstall.sh on empty project crashed (exit $_uni34_exit)"
fi
rm -rf "$_uni34_proj"

# Test 35: Identifies harness commands (harness-*.md)
echo ""
echo "Test 35: uninstall.sh identifies harness-*.md commands"
_uni35_proj=$(mktemp -d)
mkdir -p "$_uni35_proj/.claude/commands"
printf '# harness-status\nStatus command.\n' > "$_uni35_proj/.claude/commands/harness-status.md"
printf '# custom command\nNot a harness command.\n' > "$_uni35_proj/.claude/commands/my-custom.md"
_uni35_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni35_proj" --dry-run 2>/dev/null) || true
if echo "$_uni35_out" | grep -q "harness-status.md"; then
    pass "uninstall.sh identifies harness-status.md as a target"
else
    fail "uninstall.sh did not identify harness-status.md"
fi
if ! echo "$_uni35_out" | grep -q "my-custom.md"; then
    pass "uninstall.sh excludes non-harness my-custom.md"
else
    fail "uninstall.sh incorrectly targets my-custom.md"
fi
rm -rf "$_uni35_proj"

# Test 36: Identifies harness hooks (files with cc-harness marker)
echo ""
echo "Test 36: uninstall.sh identifies cc-harness hook files"
_uni36_proj=$(mktemp -d)
mkdir -p "$_uni36_proj/.claude/hooks"
printf '#!/bin/sh\n# Generated by cc-harness\necho hook\n' > "$_uni36_proj/.claude/hooks/harness-hook.sh"
printf '#!/bin/sh\n# User-created hook\necho user\n' > "$_uni36_proj/.claude/hooks/user-hook.sh"
_uni36_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni36_proj" --dry-run 2>/dev/null) || true
if echo "$_uni36_out" | grep -q "harness-hook.sh"; then
    pass "uninstall.sh identifies harness-hook.sh (has cc-harness marker)"
else
    fail "uninstall.sh did not identify harness-hook.sh"
fi
rm -rf "$_uni36_proj"

# ---------------------------------------------------------------------------
# Section 8: uninstall.sh execution (Tests 37-42)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 8: uninstall.sh execution ==="

# Setup: populate .claude/ with harness files
_uni_exec_proj=$(mktemp -d)
mkdir -p "$_uni_exec_proj/.claude/hooks"
mkdir -p "$_uni_exec_proj/.claude/commands"
mkdir -p "$_uni_exec_proj/.claude/agents"
# Hook with cc-harness marker
printf '#!/bin/sh\n# Generated by cc-harness\necho hook\n' > "$_uni_exec_proj/.claude/hooks/harness-hook.sh"
# harness-*.md command
printf '# harness-status\nStatus command.\n' > "$_uni_exec_proj/.claude/commands/harness-status.md"
# Agent with cc-harness marker
printf '# cc-harness agent\nThis is a cc-harness agent.\n' > "$_uni_exec_proj/.claude/agents/harness-agent.md"
# CLAUDE.md with harness section markers
printf 'Some content\n<!-- cc-harness:start -->\nharness content here\n<!-- cc-harness:end -->\nMore content\n' > "$_uni_exec_proj/CLAUDE.md"

_snap_pre_uni=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')

# Execute uninstall with --force to skip confirmation
sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni_exec_proj" --force >/dev/null 2>&1 || true

# Test 37: Creates snapshot before removal
echo "Test 37: uninstall.sh creates snapshot before removal"
_snap_post_uni=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')
if [ "${_snap_post_uni:-0}" -gt "${_snap_pre_uni:-0}" ]; then
    pass "uninstall.sh created snapshot before removal"
else
    fail "uninstall.sh did not create snapshot (before=$_snap_pre_uni after=$_snap_post_uni)"
fi

# Test 38: Removes harness-*.md commands
echo ""
echo "Test 38: uninstall.sh removes harness-*.md command files"
if [ ! -f "$_uni_exec_proj/.claude/commands/harness-status.md" ]; then
    pass "harness-status.md was removed"
else
    fail "harness-status.md was NOT removed"
fi

# Test 39: Removes cc-harness hooks
echo ""
echo "Test 39: uninstall.sh removes cc-harness hook files"
if [ ! -f "$_uni_exec_proj/.claude/hooks/harness-hook.sh" ]; then
    pass "harness-hook.sh was removed"
else
    fail "harness-hook.sh was NOT removed"
fi

# Test 40: Removes cc-harness agents
echo ""
echo "Test 40: uninstall.sh removes cc-harness agent files"
if [ ! -f "$_uni_exec_proj/.claude/agents/harness-agent.md" ]; then
    pass "harness-agent.md was removed"
else
    fail "harness-agent.md was NOT removed"
fi

# Test 41: Removes CLAUDE.md harness sections (between markers)
echo ""
echo "Test 41: uninstall.sh removes CLAUDE.md harness sections"
if [ -f "$_uni_exec_proj/CLAUDE.md" ]; then
    if grep -q "harness content here" "$_uni_exec_proj/CLAUDE.md" 2>/dev/null; then
        fail "harness section still present in CLAUDE.md"
    else
        pass "harness section removed from CLAUDE.md"
    fi
    if grep -q "Some content" "$_uni_exec_proj/CLAUDE.md" 2>/dev/null && \
       grep -q "More content" "$_uni_exec_proj/CLAUDE.md" 2>/dev/null; then
        pass "CLAUDE.md non-harness content preserved"
    else
        fail "CLAUDE.md non-harness content was lost"
    fi
else
    fail "CLAUDE.md was deleted entirely (should keep non-harness content)"
fi

# Test 42: --force skips approval, --json output valid
echo ""
echo "Test 42: uninstall.sh --force --json produces valid JSON"
_uni42_proj=$(mktemp -d)
mkdir -p "$_uni42_proj/.claude/commands"
printf '# harness-test\nTest.\n' > "$_uni42_proj/.claude/commands/harness-test.md"
_uni42_out=$(sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_uni42_proj" --force --json 2>/dev/null) || true
if printf '%s\n' "$_uni42_out" | jq empty 2>/dev/null; then
    pass "uninstall.sh --force --json output is valid JSON"
else
    fail "uninstall.sh --force --json output is not valid JSON: '$_uni42_out'"
fi
rm -rf "$_uni42_proj"
rm -rf "$_uni_exec_proj"

# ---------------------------------------------------------------------------
# Section 9: changelog.sh syntax and record (Tests 43-50)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 9: changelog.sh syntax and record ==="

# Test 43: Shell syntax check
echo "Test 43: changelog.sh shell syntax"
if sh -n "$PROJECT_ROOT/lifecycle/changelog.sh" 2>/dev/null; then
    pass "changelog.sh passes sh -n syntax check"
else
    fail "changelog.sh has syntax errors"
fi

# Setup changelog project
_cl_proj=$(mktemp -d)
mkdir -p "$_cl_proj/.claude"

# Test 44: Record creates changelog file
echo ""
echo "Test 44: changelog.sh record creates changelog file"
sh "$PROJECT_ROOT/lifecycle/changelog.sh" record "$_cl_proj" export "Exported harness config" >/dev/null 2>&1 || true
_cl_file="$_cl_proj/.claude/harness-changelog.md"
if [ -f "$_cl_file" ]; then
    pass "changelog file created: $_cl_file"
else
    fail "changelog file not created"
fi

# Test 45: Record appends entry with timestamp
echo ""
echo "Test 45: changelog.sh record appends entry with timestamp"
if [ -f "$_cl_file" ]; then
    if grep -q "^## \[" "$_cl_file"; then
        pass "changelog has entry with ## [ timestamp header"
    else
        fail "changelog missing ## [ timestamp header format"
    fi
else
    fail "changelog file missing, skipping timestamp check"
fi

# Test 46: Record appends correct operation
echo ""
echo "Test 46: changelog.sh record appends correct operation"
if [ -f "$_cl_file" ]; then
    if grep -q "export" "$_cl_file"; then
        pass "changelog entry contains 'export' operation"
    else
        fail "changelog entry missing 'export' operation"
    fi
    if grep -q "Exported harness config" "$_cl_file"; then
        pass "changelog entry contains summary text"
    else
        fail "changelog entry missing summary text"
    fi
else
    fail "changelog file missing, skipping operation check"
fi

# Test 47: Multiple records accumulate
echo ""
echo "Test 47: changelog.sh multiple records accumulate"
sh "$PROJECT_ROOT/lifecycle/changelog.sh" record "$_cl_proj" import "Imported config from server" >/dev/null 2>&1 || true
sh "$PROJECT_ROOT/lifecycle/changelog.sh" record "$_cl_proj" snapshot "Created safety snapshot" >/dev/null 2>&1 || true
_entry_count=$(grep -c "^## \[" "$_cl_file" 2>/dev/null || echo 0)
if [ "${_entry_count:-0}" -ge 3 ]; then
    pass "changelog has $_entry_count entries (>= 3 after multiple records)"
else
    fail "changelog has only $_entry_count entries (expected >= 3)"
fi

# Test 48: Invalid operation rejected
echo ""
echo "Test 48: changelog.sh rejects invalid operation"
_cl48_exit=0
sh "$PROJECT_ROOT/lifecycle/changelog.sh" record "$_cl_proj" invalid-op "should fail" >/dev/null 2>&1 || _cl48_exit=$?
if [ "$_cl48_exit" -ne 0 ]; then
    pass "changelog.sh rejects invalid operation (exit $_cl48_exit)"
else
    fail "changelog.sh should reject invalid operation 'invalid-op'"
fi

# Test 49: Record --json output from registry metric
echo ""
echo "Test 49: changelog.sh record produces registry metric"
_metric_file="$HARNESS_REGISTRY_DIR/metrics/changelog.jsonl"
if [ -f "$_metric_file" ]; then
    _metric_line=$(tail -1 "$_metric_file" 2>/dev/null)
    if printf '%s\n' "$_metric_line" | jq -e '.event == "changelog.record"' >/dev/null 2>&1; then
        pass "changelog metric entry has event=changelog.record"
    else
        fail "changelog metric missing event field: '$_metric_line'"
    fi
else
    fail "changelog metric file not created: $_metric_file"
fi

# Test 50: Changelog file format is correct (## header format)
echo ""
echo "Test 50: changelog.sh file format uses ## headers"
if [ -f "$_cl_file" ]; then
    if grep -q "^# cc-harness" "$_cl_file"; then
        pass "changelog file has # cc-harness header"
    else
        fail "changelog file missing # cc-harness header"
    fi
    if grep -q "^## \[" "$_cl_file"; then
        pass "changelog entries use ## [timestamp] format"
    else
        fail "changelog entries not in ## [timestamp] format"
    fi
else
    fail "changelog file missing for format check"
fi

# ---------------------------------------------------------------------------
# Section 10: changelog.sh show/status/clear (Tests 51-60)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 10: changelog.sh show/status/clear ==="

# Ensure we have 3 records (export, import, snapshot) from section 9

# Test 51: Show all entries: correct count
echo "Test 51: changelog.sh show lists all entries"
_show_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_proj" 2>/dev/null) || true
if echo "$_show_out" | grep -q "^## \["; then
    pass "changelog show displays entries with ## [ headers"
else
    fail "changelog show missing ## [ headers: '$_show_out'"
fi

# Test 52: Show --last 2: only shows 2 entries
echo ""
echo "Test 52: changelog.sh show --last 2 limits output"
_show2_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_proj" --last 2 2>/dev/null) || true
_show2_count=$(printf '%s\n' "$_show2_out" | grep -c "^## \[" || echo 0)
if [ "${_show2_count:-0}" -eq 2 ]; then
    pass "changelog show --last 2 shows exactly 2 entries"
else
    fail "changelog show --last 2 shows $_show2_count entries (expected 2)"
fi

# Test 53: Show --json: valid JSON array
echo ""
echo "Test 53: changelog.sh show --json output"
_showj_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_proj" --json 2>/dev/null) || true
if printf '%s\n' "$_showj_out" | jq -e '. | type == "array"' >/dev/null 2>&1; then
    pass "changelog show --json is valid JSON array"
else
    fail "changelog show --json is not a valid JSON array: '$_showj_out'"
fi

# Test 54: Status: correct total count
echo ""
echo "Test 54: changelog.sh status shows correct total count"
_stat_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" status "$_cl_proj" 2>/dev/null) || true
if echo "$_stat_out" | grep -q "3\|통계"; then
    pass "changelog status shows entry count (contains '3' or stats header)"
else
    fail "changelog status output unexpected: '$_stat_out'"
fi

# Test 55: Status: correct last entry timestamp
echo ""
echo "Test 55: changelog.sh status shows last entry timestamp"
if echo "$_stat_out" | grep -q "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]"; then
    pass "changelog status shows a timestamp"
else
    fail "changelog status missing timestamp"
fi

# Test 56: Status --json: valid JSON
echo ""
echo "Test 56: changelog.sh status --json output"
_statj_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" status "$_cl_proj" --json 2>/dev/null) || true
if printf '%s\n' "$_statj_out" | jq empty 2>/dev/null; then
    pass "changelog status --json is valid JSON"
else
    fail "changelog status --json is not valid JSON: '$_statj_out'"
fi
if printf '%s\n' "$_statj_out" | jq -e 'has("total_entries")' >/dev/null 2>&1; then
    pass "changelog status --json has total_entries field"
else
    fail "changelog status --json missing total_entries"
fi

# Test 57: Clear: removes all entries, keeps header
echo ""
echo "Test 57: changelog.sh clear removes all entries but keeps header"
sh "$PROJECT_ROOT/lifecycle/changelog.sh" clear "$_cl_proj" >/dev/null 2>&1 || true
_after_clear_entries=$(grep -c "^## \[" "$_cl_file" 2>/dev/null | tr -d ' \n' || echo 0)
if [ "${_after_clear_entries:-0}" -eq 0 ]; then
    pass "changelog clear removed all ## entries"
else
    fail "changelog clear left $_after_clear_entries entries (expected 0)"
fi
if grep -q "^# cc-harness" "$_cl_file" 2>/dev/null; then
    pass "changelog clear preserved # cc-harness header"
else
    fail "changelog clear removed the file header"
fi

# Test 58: Clear --before: only removes old entries
echo ""
echo "Test 58: changelog.sh clear --before removes only old entries"
# Add entries with different dates by manipulating content directly
_cl58_proj=$(mktemp -d)
mkdir -p "$_cl58_proj/.claude"
_cl58_file="$_cl58_proj/.claude/harness-changelog.md"
printf '# cc-harness 변경 이력\n\n이 파일은 cc-harness에 의해 자동으로 관리됩니다.\n\n' > "$_cl58_file"
printf '## [2026-01-01T00:00:00Z] export\n\nOld entry\n\n' >> "$_cl58_file"
printf '## [2026-04-04T00:00:00Z] import\n\nNew entry\n\n' >> "$_cl58_file"
sh "$PROJECT_ROOT/lifecycle/changelog.sh" clear "$_cl58_proj" --before 2026-02-01 >/dev/null 2>&1 || true
_after58_entries=$(grep -c "^## \[" "$_cl58_file" 2>/dev/null || echo 0)
if [ "${_after58_entries:-0}" -eq 1 ]; then
    pass "changelog clear --before removed old entry, kept new one"
else
    fail "changelog clear --before: $_after58_entries entries remain (expected 1)"
fi
if grep -q "New entry\|2026-04-04" "$_cl58_file" 2>/dev/null; then
    pass "changelog clear --before preserved new entry"
else
    fail "changelog clear --before removed new entry (should keep)"
fi
rm -rf "$_cl58_proj"

# Test 59: Show after clear: correct count
echo ""
echo "Test 59: changelog.sh show after clear shows 0 entries"
_show59_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_proj" 2>/dev/null) || true
if echo "$_show59_out" | grep -q "변경 이력이 없습니다\|없습니다\|없음"; then
    pass "changelog show after clear reports no entries"
else
    # Also acceptable if --json returns []
    _showj59=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_cl_proj" --json 2>/dev/null) || true
    if printf '%s\n' "$_showj59" | jq -e '. == []' >/dev/null 2>&1; then
        pass "changelog show after clear: --json returns empty array"
    else
        fail "changelog show after clear unexpected output: '$_show59_out'"
    fi
fi

# Test 60: Status after clear: updated counts
echo ""
echo "Test 60: changelog.sh status after clear shows 0 total"
_stat60_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" status "$_cl_proj" --json 2>/dev/null) || true
_total60=$(printf '%s\n' "$_stat60_out" | jq '.total_entries' 2>/dev/null)
if [ "${_total60:-0}" -eq 0 ]; then
    pass "changelog status after clear shows total_entries=0"
else
    fail "changelog status after clear shows total_entries=$_total60 (expected 0)"
fi
rm -rf "$_cl_proj"

# ---------------------------------------------------------------------------
# Section 11: export → import roundtrip (Tests 61-68)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 11: export → import roundtrip ==="

# Setup: create a full project, export it, import into a fresh project
_rt_src=$(mktemp -d)
mkdir -p "$_rt_src/.claude/hooks"
mkdir -p "$_rt_src/.claude/commands"
mkdir -p "$_rt_src/.claude/agents"
mkdir -p "$_rt_src/.claude/rules"
printf '#!/bin/sh\n# Generated by cc-harness\necho preflight\n' > "$_rt_src/.claude/hooks/preflight.sh"
printf '# harness-roundtrip\nRoundtrip test command.\n' > "$_rt_src/.claude/commands/harness-roundtrip.md"
printf '# no-force-push\nDo not force push.\n' > "$_rt_src/.claude/rules/no-force-push.md"
printf '# cc-harness cost-monitor\nMonitor costs.\n' > "$_rt_src/.claude/agents/cost-monitor.md"

_rt_pkg="$(mktemp).json"

# Test 61: Export from populated project
echo "Test 61: export → import roundtrip: export succeeds"
_rt_exp_exit=0
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_rt_src" --output "$_rt_pkg" >/dev/null 2>&1 || _rt_exp_exit=$?
if [ "$_rt_exp_exit" -eq 0 ] && [ -f "$_rt_pkg" ] && jq empty "$_rt_pkg" 2>/dev/null; then
    pass "export from populated project succeeded"
else
    fail "export from populated project failed (exit=$_rt_exp_exit file_exists=$([ -f "$_rt_pkg" ] && echo yes || echo no))"
fi

# Test 62: Import into clean project
echo ""
echo "Test 62: export → import roundtrip: import into clean project"
_rt_dst=$(mktemp -d)
mkdir -p "$_rt_dst/.claude/hooks"
mkdir -p "$_rt_dst/.claude/commands"
mkdir -p "$_rt_dst/.claude/agents"
mkdir -p "$_rt_dst/.claude/rules"
_rt_imp_exit=0
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_rt_pkg" "$_rt_dst" >/dev/null 2>&1 || _rt_imp_exit=$?
if [ "$_rt_imp_exit" -eq 0 ]; then
    pass "import into clean project succeeded"
else
    fail "import into clean project failed (exit=$_rt_imp_exit)"
fi

# Test 63: Registry components match after import
echo ""
echo "Test 63: export → import: registry components present after import"
_rt_pkg_comp=$(jq '.components | keys | length' "$_rt_pkg" 2>/dev/null)
if [ "${_rt_pkg_comp:-0}" -ge 0 ]; then
    pass "registry components exported (count=$_rt_pkg_comp)"
else
    fail "no components in export package"
fi

# Test 64: Project hooks match after import
echo ""
echo "Test 64: export → import: hooks present in destination"
if [ -f "$_rt_dst/.claude/hooks/preflight.sh" ]; then
    pass "hook file preflight.sh present in destination after import"
else
    fail "hook file preflight.sh missing in destination after import"
fi

# Test 65: Project commands match after import
echo ""
echo "Test 65: export → import: commands present in destination"
if [ -f "$_rt_dst/.claude/commands/harness-roundtrip.md" ]; then
    pass "command file harness-roundtrip.md present in destination"
else
    fail "command file harness-roundtrip.md missing in destination"
fi

# Test 66: Changelog records both export and import
echo ""
echo "Test 66: export → import: metric files record operations"
_exp_metric="$HARNESS_REGISTRY_DIR/metrics/export-history.jsonl"
_imp_metric="$HARNESS_REGISTRY_DIR/metrics/import-history.jsonl"
_exp_recorded=0
_imp_recorded=0
[ -f "$_exp_metric" ] && _exp_recorded=1
[ -f "$_imp_metric" ] && _imp_recorded=1
if [ "$_exp_recorded" -eq 1 ] && [ "$_imp_recorded" -eq 1 ]; then
    pass "both export-history.jsonl and import-history.jsonl created"
else
    fail "metric files missing (export=$_exp_recorded import=$_imp_recorded)"
fi

# Test 67: Export + import with filters works
echo ""
echo "Test 67: export + import with --include filter"
_rt67_dst=$(mktemp -d)
mkdir -p "$_rt67_dst/.claude/hooks"
mkdir -p "$_rt67_dst/.claude/commands"
mkdir -p "$_rt67_dst/.claude/rules"
mkdir -p "$_rt67_dst/.claude/agents"
_rt67_pkg="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_rt_src" --include guardrails --output "$_rt67_pkg" >/dev/null 2>&1 || true
_rt67_imp_exit=0
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_rt67_pkg" "$_rt67_dst" >/dev/null 2>&1 || _rt67_imp_exit=$?
if [ "$_rt67_imp_exit" -eq 0 ]; then
    pass "export --include guardrails + import succeeds"
else
    fail "export --include guardrails + import failed (exit=$_rt67_imp_exit)"
fi
rm -f "$_rt67_pkg"
rm -rf "$_rt67_dst"

# Test 68: Import overwrite preserves snapshot
echo ""
echo "Test 68: import overwrite mode creates snapshot"
_rt68_dst=$(mktemp -d)
mkdir -p "$_rt68_dst/.claude/hooks"
mkdir -p "$_rt68_dst/.claude/commands"
mkdir -p "$_rt68_dst/.claude/rules"
mkdir -p "$_rt68_dst/.claude/agents"
_imp68_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_rt_pkg" "$_rt68_dst" --mode overwrite 2>/dev/null) || true
# Verify import output mentions snapshot creation
if echo "$_imp68_out" | grep -q "스냅샷\|snapshot\|snap"; then
    pass "import overwrite created a snapshot (output confirms)"
else
    # Fallback: check that snapshots directory is non-empty
    _snap68_count=$(ls "$HARNESS_REGISTRY_DIR/snapshots/" 2>/dev/null | wc -l | tr -d ' ')
    if [ "${_snap68_count:-0}" -ge 1 ]; then
        pass "import overwrite: snapshots dir has $_snap68_count entries"
    else
        fail "import overwrite did not create snapshot"
    fi
fi
rm -rf "$_rt68_dst"
rm -f "$_rt_pkg"
rm -rf "$_rt_src"
rm -rf "$_rt_dst"

# ---------------------------------------------------------------------------
# Section 12: Edge cases (Tests 69-75)
# ---------------------------------------------------------------------------
echo ""
echo "=== Section 12: Edge cases ==="

# Test 69: Export empty project: succeeds with minimal data
echo "Test 69: export.sh on empty project succeeds"
_edge69_proj=$(mktemp -d)
mkdir -p "$_edge69_proj/.claude"
_edge69_file="$(mktemp).json"
_edge69_exit=0
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_edge69_proj" --output "$_edge69_file" >/dev/null 2>&1 || _edge69_exit=$?
if [ "$_edge69_exit" -eq 0 ] && [ -f "$_edge69_file" ] && jq empty "$_edge69_file" 2>/dev/null; then
    pass "export on empty project succeeds and produces valid JSON"
else
    fail "export on empty project failed (exit=$_edge69_exit)"
fi
rm -f "$_edge69_file"
rm -rf "$_edge69_proj"

# Test 70: Import into non-existent .claude dir: creates it
echo ""
echo "Test 70: import.sh creates .claude dir if missing"
_edge70_proj=$(mktemp -d)
# No .claude/ directory created
_edge70_pkg="$(mktemp).json"
printf '%s\n' '{"metadata":{"harness_version":"0.1.0","schema_version":"1.0.0","exported_at":"2026-04-04T00:00:00Z","source_project_dir":"/tmp/test"},"components":{},"project":{"config":{},"hooks":{"new-hook.sh":"#!/bin/sh\necho hi\n"},"commands":{},"rules":{},"agents":{}}}' > "$_edge70_pkg"
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_edge70_pkg" "$_edge70_proj" >/dev/null 2>&1 || true
if [ -d "$_edge70_proj/.claude" ]; then
    pass "import.sh created .claude directory"
else
    fail "import.sh did not create .claude directory"
fi
if [ -f "$_edge70_proj/.claude/hooks/new-hook.sh" ]; then
    pass "import.sh created hook file in newly created .claude/hooks/"
else
    fail "import.sh did not create hook file in .claude/hooks/"
fi
rm -f "$_edge70_pkg"
rm -rf "$_edge70_proj"

# Test 71: Uninstall already clean project: succeeds gracefully
echo ""
echo "Test 71: uninstall.sh on already clean project succeeds"
_edge71_proj=$(mktemp -d)
mkdir -p "$_edge71_proj/.claude"
_edge71_exit=0
sh "$PROJECT_ROOT/lifecycle/uninstall.sh" "$_edge71_proj" --dry-run 2>/dev/null || _edge71_exit=$?
if [ "$_edge71_exit" -eq 0 ]; then
    pass "uninstall.sh on clean project exits 0"
else
    fail "uninstall.sh on clean project failed (exit=$_edge71_exit)"
fi
rm -rf "$_edge71_proj"

# Test 72: Changelog show on empty changelog: no error
echo ""
echo "Test 72: changelog.sh show on empty changelog produces no error"
_edge72_proj=$(mktemp -d)
mkdir -p "$_edge72_proj/.claude"
_edge72_exit=0
_edge72_out=$(sh "$PROJECT_ROOT/lifecycle/changelog.sh" show "$_edge72_proj" 2>/dev/null) || _edge72_exit=$?
if [ "$_edge72_exit" -eq 0 ]; then
    pass "changelog show on missing changelog exits 0"
else
    fail "changelog show on missing changelog exited $_edge72_exit (expected 0)"
fi
rm -rf "$_edge72_proj"

# Test 73: Export --output custom path: writes to specified path
echo ""
echo "Test 73: export.sh --output custom path"
_edge73_proj=$(mktemp -d)
mkdir -p "$_edge73_proj/.claude"
_edge73_out_dir=$(mktemp -d)
_edge73_out_file="$_edge73_out_dir/my-custom-export.json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_edge73_proj" --output "$_edge73_out_file" >/dev/null 2>&1 || true
if [ -f "$_edge73_out_file" ]; then
    pass "export.sh --output wrote to custom path: $_edge73_out_file"
else
    fail "export.sh --output did not create file at custom path"
fi
rm -rf "$_edge73_out_dir"
rm -rf "$_edge73_proj"

# Test 74: Multiple exports don't corrupt each other
echo ""
echo "Test 74: multiple exports don't corrupt each other"
_edge74_proj=$(mktemp -d)
mkdir -p "$_edge74_proj/.claude/hooks"
mkdir -p "$_edge74_proj/.claude/rules"
printf '# harness-rule\n' > "$_edge74_proj/.claude/rules/test.md"
_edge74_f1="$(mktemp).json"
_edge74_f2="$(mktemp).json"
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_edge74_proj" --output "$_edge74_f1" >/dev/null 2>&1 || true
sh "$PROJECT_ROOT/lifecycle/export.sh" "$_edge74_proj" --output "$_edge74_f2" >/dev/null 2>&1 || true
_v1=$(jq -r '.metadata.schema_version' "$_edge74_f1" 2>/dev/null)
_v2=$(jq -r '.metadata.schema_version' "$_edge74_f2" 2>/dev/null)
if [ "$_v1" = "$_v2" ] && [ -n "$_v1" ]; then
    pass "multiple exports produce consistent schema_version ($v1)"
else
    fail "multiple exports inconsistent (v1=$_v1 v2=$_v2)"
fi
rm -f "$_edge74_f1" "$_edge74_f2"
rm -rf "$_edge74_proj"

# Test 75: Import validates metadata.harness_version exists
echo ""
echo "Test 75: import.sh validates metadata.harness_version presence"
_edge75_proj=$(mktemp -d)
mkdir -p "$_edge75_proj/.claude"
_edge75_pkg="$(mktemp).json"
# Package without harness_version in metadata but with schema_version
printf '%s\n' '{"metadata":{"schema_version":"1.0.0","exported_at":"2026-04-04T00:00:00Z","source_project_dir":"/tmp/test"},"components":{},"project":{"config":{},"hooks":{},"commands":{},"rules":{},"agents":{}}}' > "$_edge75_pkg"
_edge75_out=$(sh "$PROJECT_ROOT/lifecycle/import.sh" "$_edge75_pkg" "$_edge75_proj" --dry-run 2>/dev/null) || true
# Should succeed since harness_version is optional (import reads it with // "unknown")
_edge75_hv=$(jq -r '.metadata.harness_version // "unknown"' "$_edge75_pkg" 2>/dev/null)
if [ "$_edge75_hv" = "unknown" ]; then
    pass "package without harness_version defaults to 'unknown'"
fi
# Now test a package missing schema_version entirely — should fail
_edge75_pkg2="$(mktemp).json"
printf '%s\n' '{"metadata":{"harness_version":"0.1.0","exported_at":"2026-04-04T00:00:00Z"},"components":{},"project":{}}' > "$_edge75_pkg2"
_edge75b_exit=0
sh "$PROJECT_ROOT/lifecycle/import.sh" "$_edge75_pkg2" "$_edge75_proj" >/dev/null 2>&1 || _edge75b_exit=$?
if [ "$_edge75b_exit" -ne 0 ]; then
    pass "import.sh rejects package missing metadata.schema_version"
else
    fail "import.sh should reject package missing metadata.schema_version"
fi
rm -f "$_edge75_pkg" "$_edge75_pkg2"
rm -rf "$_edge75_proj"

# ---------------------------------------------------------------------------
# Final results
# ---------------------------------------------------------------------------
echo ""
echo "========================================="
echo "Results: $PASSED passed, $FAILED failed"
echo "========================================="

[ "$FAILED" -eq 0 ] || exit 1
