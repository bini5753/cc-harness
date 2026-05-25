#!/bin/sh
# test-checker.sh — Phase 4 smoke tests for checker/ (preflight, auto-fix, snapshot)
# Usage: sh tests/test-checker.sh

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

# Use temp dirs
export HARNESS_REGISTRY_DIR=$(mktemp -d)
TEST_PROJ=$(mktemp -d)
trap 'rm -rf "$HARNESS_REGISTRY_DIR" "$TEST_PROJ"' EXIT

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# -------------------------------------------------------
# Test 1: snapshot.sh create — creates snapshot with metadata
# -------------------------------------------------------
echo "Test 1: snapshot.sh create"

SNAP_ID=$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$TEST_PROJ" "test-label" 2>/dev/null)
if [ -n "$SNAP_ID" ]; then
    pass "snapshot create returned ID: $SNAP_ID"
else
    fail "snapshot create returned empty"
fi

# Verify snapshot directory exists
SNAP_DIR="$HARNESS_REGISTRY_DIR/snapshots/$SNAP_ID"
if [ -d "$SNAP_DIR" ]; then
    pass "snapshot directory exists"
else
    fail "snapshot directory missing: $SNAP_DIR"
fi

# Verify metadata.json
if [ -f "$SNAP_DIR/metadata.json" ]; then
    LABEL=$(jq -r '.label' "$SNAP_DIR/metadata.json" 2>/dev/null)
    if [ "$LABEL" = "test-label" ]; then
        pass "metadata.json label=test-label"
    else
        fail "metadata.json label='$LABEL' expected 'test-label'"
    fi
else
    fail "metadata.json missing"
fi

# Verify registry state copied
if [ -f "$SNAP_DIR/registry/schema-version.json" ]; then
    pass "registry state included in snapshot"
else
    fail "registry state missing from snapshot"
fi

# -------------------------------------------------------
# Test 2: snapshot.sh list — shows snapshots
# -------------------------------------------------------
echo ""
echo "Test 2: snapshot.sh list"

LIST_OUT=$(sh "$PROJECT_ROOT/checker/snapshot.sh" list 2>/dev/null)
if echo "$LIST_OUT" | grep -q "$SNAP_ID"; then
    pass "snapshot list includes created snapshot"
else
    fail "snapshot list does not include $SNAP_ID"
fi

if echo "$LIST_OUT" | grep -q "test-label"; then
    pass "snapshot list shows label"
else
    fail "snapshot list missing label"
fi

# -------------------------------------------------------
# Test 3: snapshot.sh restore --dry-run
# -------------------------------------------------------
echo ""
echo "Test 3: snapshot.sh restore --dry-run"

RESTORE_DRY=$(sh "$PROJECT_ROOT/checker/snapshot.sh" restore "$SNAP_ID" "$TEST_PROJ" --dry-run 2>/dev/null)
if echo "$RESTORE_DRY" | grep -q "DRY-RUN"; then
    pass "restore --dry-run outputs preview"
else
    fail "restore --dry-run missing preview output"
fi

# -------------------------------------------------------
# Test 4: snapshot.sh restore — actual restore
# -------------------------------------------------------
echo ""
echo "Test 4: snapshot.sh restore (actual)"

# Create a file to verify it gets restored
echo "test content" > "$TEST_PROJ/CLAUDE.md"

# Create another snapshot with the file
SNAP2_ID=$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$TEST_PROJ" "with-claude-md" 2>/dev/null)

# Delete the file
rm -f "$TEST_PROJ/CLAUDE.md"

# Restore
sh "$PROJECT_ROOT/checker/snapshot.sh" restore "$SNAP2_ID" "$TEST_PROJ" 2>/dev/null

if [ -f "$TEST_PROJ/CLAUDE.md" ]; then
    RESTORED_CONTENT=$(cat "$TEST_PROJ/CLAUDE.md")
    if [ "$RESTORED_CONTENT" = "test content" ]; then
        pass "CLAUDE.md restored with correct content"
    else
        fail "CLAUDE.md content mismatch after restore"
    fi
else
    fail "CLAUDE.md not restored"
fi

# -------------------------------------------------------
# Test 5: preflight.sh on empty project — should warn (not crash)
# -------------------------------------------------------
echo ""
echo "Test 5: preflight.sh on empty project"

EMPTY_PROJ=$(mktemp -d)
PF_EXIT=0
PF_OUT=$(sh "$PROJECT_ROOT/checker/preflight.sh" "$EMPTY_PROJ" --no-snapshot 2>/dev/null) || PF_EXIT=$?

if [ -n "$PF_OUT" ]; then
    pass "preflight runs on empty project without crashing"
else
    fail "preflight produced no output on empty project"
fi

# Should have warnings (CLAUDE.md missing etc) but not necessarily fail
if echo "$PF_OUT" | grep -q "WARN\|FAIL\|PASS"; then
    pass "preflight output contains check results"
else
    fail "preflight output missing check results"
fi
rm -rf "$EMPTY_PROJ"

# -------------------------------------------------------
# Test 6: preflight.sh --json output is valid JSON
# -------------------------------------------------------
echo ""
echo "Test 6: preflight.sh --json output"

PF_JSON_OUT=$(sh "$PROJECT_ROOT/checker/preflight.sh" "$TEST_PROJ" --json --no-snapshot 2>/dev/null) || true

VALID=$(echo "$PF_JSON_OUT" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null || echo "invalid")
if [ "$VALID" = "ok" ]; then
    pass "preflight --json output is valid JSON"
else
    fail "preflight --json output is not valid JSON"
fi

# Check JSON structure has required fields
HAS_FIELDS=$(echo "$PF_JSON_OUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
ok = all(k in d for k in ['total', 'pass', 'warn', 'fail', 'checks', 'fixable'])
print('ok' if ok else 'missing')
" 2>/dev/null || echo "error")

if [ "$HAS_FIELDS" = "ok" ]; then
    pass "preflight JSON has all required fields (total/pass/warn/fail/checks/fixable)"
else
    fail "preflight JSON missing required fields"
fi

# -------------------------------------------------------
# Test 7: preflight.sh on configured project — checks pass
# -------------------------------------------------------
echo ""
echo "Test 7: preflight.sh on configured project"

# Set up a minimal configured project
CONFIGURED_PROJ=$(mktemp -d)
mkdir -p "$CONFIGURED_PROJ/.claude/commands"
mkdir -p "$CONFIGURED_PROJ/.claude/rules"

cat > "$CONFIGURED_PROJ/CLAUDE.md" <<'EOF'
# Test Project

This is a test project for preflight checking.

## Build
npm run build

## Test
npm test
EOF

cat > "$CONFIGURED_PROJ/.claude/settings.json" <<'SEOF'
{
  "permissions": {
    "allow": ["Read", "Glob", "Grep"],
    "deny": ["rm -rf /", "git push --force", "DROP TABLE"]
  },
  "hooks": {}
}
SEOF

cat > "$CONFIGURED_PROJ/.claude/commands/status.md" <<'CEOF'
---
name: status
description: Show project status
---
# Status
Show current project status.
CEOF

PF_CFG_EXIT=0
PF_CFG_OUT=$(sh "$PROJECT_ROOT/checker/preflight.sh" "$CONFIGURED_PROJ" --no-snapshot 2>/dev/null) || PF_CFG_EXIT=$?

if echo "$PF_CFG_OUT" | grep -q "PASS.*CLAUDE.md"; then
    pass "configured project: CLAUDE.md check passes"
else
    fail "configured project: CLAUDE.md check did not pass"
fi

if echo "$PF_CFG_OUT" | grep -q "PASS.*보안"; then
    pass "configured project: security check passes (deny rules present)"
else
    fail "configured project: security check did not pass"
fi

rm -rf "$CONFIGURED_PROJ"

# -------------------------------------------------------
# Test 8: preflight.sh detects oversized CLAUDE.md
# -------------------------------------------------------
echo ""
echo "Test 8: preflight.sh detects oversized CLAUDE.md"

BIG_PROJ=$(mktemp -d)
# Generate 200-line CLAUDE.md
for i in $(seq 1 200); do
    echo "# Line $i — filler content for size test"
done > "$BIG_PROJ/CLAUDE.md"

PF_BIG_OUT=$(sh "$PROJECT_ROOT/checker/preflight.sh" "$BIG_PROJ" --no-snapshot 2>/dev/null) || true

if echo "$PF_BIG_OUT" | grep -q "FAIL.*150줄 초과"; then
    pass "oversized CLAUDE.md (200 lines) flagged as FAIL"
else
    fail "oversized CLAUDE.md not detected"
fi
rm -rf "$BIG_PROJ"

# -------------------------------------------------------
# Test 9: auto-fix.sh --dry-run does not modify files
# -------------------------------------------------------
echo ""
echo "Test 9: auto-fix.sh --dry-run"

DRY_PROJ=$(mktemp -d)
AF_OUT=$(sh "$PROJECT_ROOT/checker/auto-fix.sh" "$DRY_PROJ" --dry-run 2>/dev/null) || true

# Should not create settings.json in dry-run
if [ ! -f "$DRY_PROJ/.claude/settings.json" ]; then
    pass "auto-fix --dry-run did not create files"
else
    fail "auto-fix --dry-run created files (should not)"
fi

if echo "$AF_OUT" | grep -q "DRY-RUN\|자동 수정 항목 없음"; then
    pass "auto-fix --dry-run output is correct"
else
    fail "auto-fix --dry-run output unexpected"
fi
rm -rf "$DRY_PROJ"

# -------------------------------------------------------
# Test 10: harness-audit.md is fully implemented (not stub)
# -------------------------------------------------------
echo ""
echo "Test 10: harness-audit.md completeness"

AUDIT_MD="$PROJECT_ROOT/commands/harness-audit.md"

if [ ! -f "$AUDIT_MD" ]; then
    fail "harness-audit.md not found"
else
    if grep -q "현재는 스텁입니다" "$AUDIT_MD" 2>/dev/null; then
        fail "harness-audit.md is still a stub"
    else
        pass "harness-audit.md is not a stub"
    fi

    if grep -q "갭 분석" "$AUDIT_MD" 2>/dev/null; then
        pass "harness-audit.md contains: 갭 분석"
    else
        fail "harness-audit.md missing: 갭 분석"
    fi

    if grep -q "컨텍스트 효율" "$AUDIT_MD" 2>/dev/null; then
        pass "harness-audit.md contains: 컨텍스트 효율"
    else
        fail "harness-audit.md missing: 컨텍스트 효율"
    fi

    if grep -q "Auto Mode" "$AUDIT_MD" 2>/dev/null; then
        pass "harness-audit.md contains: Auto Mode 적합성"
    else
        fail "harness-audit.md missing: Auto Mode"
    fi

    if grep -q "스케줄링" "$AUDIT_MD" 2>/dev/null; then
        pass "harness-audit.md contains: 스케줄링 기회"
    else
        fail "harness-audit.md missing: 스케줄링"
    fi

    if grep -q "배경 에이전트" "$AUDIT_MD" 2>/dev/null; then
        pass "harness-audit.md contains: 배경 에이전트 활용도"
    else
        fail "harness-audit.md missing: 배경 에이전트"
    fi

    LINE_COUNT=$(wc -l < "$AUDIT_MD" | tr -d ' ')
    if [ "$LINE_COUNT" -ge 80 ]; then
        pass "harness-audit.md has $LINE_COUNT lines (>= 80)"
    else
        fail "harness-audit.md has only $LINE_COUNT lines (need >= 80)"
    fi
fi

# -------------------------------------------------------
# Test 11: harness-rollback.md is fully implemented (not stub)
# -------------------------------------------------------
echo ""
echo "Test 11: harness-rollback.md completeness"

ROLLBACK_MD="$PROJECT_ROOT/commands/harness-rollback.md"

if [ ! -f "$ROLLBACK_MD" ]; then
    fail "harness-rollback.md not found"
else
    if grep -q "현재는 스텁입니다" "$ROLLBACK_MD" 2>/dev/null; then
        fail "harness-rollback.md is still a stub"
    else
        pass "harness-rollback.md is not a stub"
    fi

    if grep -q "snapshot" "$ROLLBACK_MD" 2>/dev/null; then
        pass "harness-rollback.md contains: snapshot"
    else
        fail "harness-rollback.md missing: snapshot"
    fi

    if grep -q "dry-run" "$ROLLBACK_MD" 2>/dev/null; then
        pass "harness-rollback.md contains: --dry-run"
    else
        fail "harness-rollback.md missing: --dry-run"
    fi

    if grep -q "안전 스냅샷\|pre-restore\|안전본" "$ROLLBACK_MD" 2>/dev/null; then
        pass "harness-rollback.md contains: safety snapshot"
    else
        fail "harness-rollback.md missing: safety snapshot"
    fi

    LINE_COUNT=$(wc -l < "$ROLLBACK_MD" | tr -d ' ')
    if [ "$LINE_COUNT" -ge 50 ]; then
        pass "harness-rollback.md has $LINE_COUNT lines (>= 50)"
    else
        fail "harness-rollback.md has only $LINE_COUNT lines (need >= 50)"
    fi
fi

# -------------------------------------------------------
# Test 12: checker/ files all have valid bash syntax
# -------------------------------------------------------
echo ""
echo "Test 12: checker/ bash syntax validation"

ALL_SYNTAX_OK=1
for _f in "$PROJECT_ROOT/checker"/*.sh; do
    [ -f "$_f" ] || continue
    if bash -n "$_f" 2>/dev/null; then
        pass "$(basename "$_f") bash syntax OK"
    else
        fail "$(basename "$_f") bash syntax error"
        ALL_SYNTAX_OK=0
    fi
done

# -------------------------------------------------------
# Summary
# -------------------------------------------------------
echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ] || exit 1
