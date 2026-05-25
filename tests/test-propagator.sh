#!/bin/sh
# test-propagator.sh — Phase 6 smoke tests for propagator/
# Usage: sh tests/test-propagator.sh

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
TARGET_PROJ_A=$(mktemp -d)
TARGET_PROJ_B=$(mktemp -d)
trap 'rm -rf "$HARNESS_REGISTRY_DIR" "$TARGET_PROJ_A" "$TARGET_PROJ_B"' EXIT

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# Set up target project A with harness files
mkdir -p "$TARGET_PROJ_A/.claude"
echo "# Project A CLAUDE.md" > "$TARGET_PROJ_A/CLAUDE.md"
cat > "$TARGET_PROJ_A/.claude/settings.json" <<'SJEOF'
{"permissions":{"allow":["Read"],"deny":["Bash(rm -rf *)"]}}
SJEOF

# Set up target project B (minimal)
echo "# Project B" > "$TARGET_PROJ_B/CLAUDE.md"

# -------------------------------------------------------
# Test 1: backup.sh syntax
# -------------------------------------------------------
echo "Test 1: backup.sh syntax"

if sh -n "$PROJECT_ROOT/propagator/backup.sh" 2>/dev/null; then
    pass "backup.sh bash syntax OK"
else
    fail "backup.sh bash syntax error"
fi

# -------------------------------------------------------
# Test 2: backup.sh creates propagation snapshot
# -------------------------------------------------------
echo "Test 2: backup.sh creates propagation snapshot"

SNAP_ID=$(sh "$PROJECT_ROOT/propagator/backup.sh" "$TARGET_PROJ_A" 2>/dev/null)
if [ -n "$SNAP_ID" ]; then
    pass "backup.sh returned snapshot ID"
else
    fail "backup.sh returned empty snapshot ID"
fi

# Check snapshot dir exists
if [ -d "$HARNESS_REGISTRY_DIR/snapshots/$SNAP_ID" ]; then
    pass "snapshot directory created"
else
    fail "snapshot directory not found: $SNAP_ID"
fi

# Check label contains 'propagat'
META_FILE="$HARNESS_REGISTRY_DIR/snapshots/$SNAP_ID/metadata.json"
if [ -f "$META_FILE" ]; then
    LABEL=$(jq -r '.label' "$META_FILE" 2>/dev/null)
    case "$LABEL" in
        *propagat*) pass "snapshot label contains 'propagat' (label=$LABEL)" ;;
        *) fail "snapshot label missing 'propagat' (label=$LABEL)" ;;
    esac
else
    fail "metadata.json not found in snapshot"
fi

# Check project files were captured
if [ -f "$HARNESS_REGISTRY_DIR/snapshots/$SNAP_ID/project/CLAUDE.md" ]; then
    pass "snapshot captured CLAUDE.md"
else
    fail "snapshot missing CLAUDE.md"
fi

# -------------------------------------------------------
# Test 3: propagate.sh syntax
# -------------------------------------------------------
echo "Test 3: propagate.sh syntax"

if sh -n "$PROJECT_ROOT/propagator/propagate.sh" 2>/dev/null; then
    pass "propagate.sh bash syntax OK"
else
    fail "propagate.sh bash syntax error"
fi

# -------------------------------------------------------
# Test 4: propagate.sh with empty update-queue
# -------------------------------------------------------
echo "Test 4: propagate.sh with empty update-queue"

EMPTY_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json 2>/dev/null)
if echo "$EMPTY_RESULT" | jq -e '.total_updates == 0' >/dev/null 2>&1; then
    pass "empty queue reports 0 updates"
else
    fail "empty queue did not report 0 updates"
fi

EXIT_CODE=0
sh "$PROJECT_ROOT/propagator/propagate.sh" >/dev/null 2>&1 || EXIT_CODE=$?
if [ "$EXIT_CODE" -eq 0 ]; then
    pass "empty queue exits 0 (normal)"
else
    fail "empty queue exits $EXIT_CODE (expected 0)"
fi

# -------------------------------------------------------
# Test 5: propagate.sh with update in queue
# -------------------------------------------------------
echo "Test 5: propagate.sh with update in queue"

# Create an approved update
mkdir -p "$HARNESS_REGISTRY_DIR/update-queue"
cat > "$HARNESS_REGISTRY_DIR/update-queue/update-001.json" <<'UEOF'
{
  "id": "update-001",
  "type": "tool_suggestion",
  "title": "Add eslint configuration",
  "source": "scout",
  "approved_at": "2026-04-04T10:00:00Z",
  "targets": [],
  "payload": {
    "action": "add_config",
    "files": {
      ".claude/settings.json": {
        "merge_strategy": "deep_merge",
        "content": {"permissions":{"allow":["Read","Glob","Grep"]}}
      }
    },
    "claude_md_append": "\n## ESLint\n- Run `npx eslint .` before committing\n"
  }
}
UEOF

# Run propagation targeting project A
PROP_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json --target "$TARGET_PROJ_A" 2>/dev/null)

if echo "$PROP_RESULT" | jq -e '.total_updates >= 1' >/dev/null 2>&1; then
    pass "propagation found 1 update"
else
    fail "propagation did not find update"
fi

if echo "$PROP_RESULT" | jq -e '.results[0].status == "applied"' >/dev/null 2>&1; then
    pass "update status is 'applied'"
else
    fail "update status is not 'applied'"
fi

# Check that snapshot was created
if echo "$PROP_RESULT" | jq -e '.results[0].snapshot_id' >/dev/null 2>&1; then
    pass "snapshot_id recorded in result"
else
    fail "snapshot_id missing from result"
fi

# -------------------------------------------------------
# Test 6: propagate.sh applies payload to target project
# -------------------------------------------------------
echo "Test 6: propagate.sh applies payload to target project"

# Check CLAUDE.md was appended
if grep -q "ESLint" "$TARGET_PROJ_A/CLAUDE.md" 2>/dev/null; then
    pass "CLAUDE.md updated with ESLint section"
else
    fail "CLAUDE.md not updated"
fi

# Check settings.json was merged
if [ -f "$TARGET_PROJ_A/.claude/settings.json" ]; then
    if jq -e '.permissions.allow' "$TARGET_PROJ_A/.claude/settings.json" >/dev/null 2>&1; then
        pass "settings.json has permissions.allow"
    else
        fail "settings.json missing permissions.allow"
    fi
    # Original deny rule should survive deep merge
    if jq -e '.permissions.deny' "$TARGET_PROJ_A/.claude/settings.json" >/dev/null 2>&1; then
        pass "settings.json preserved original deny rules (deep merge)"
    else
        fail "settings.json lost deny rules (deep merge failed)"
    fi
else
    fail "settings.json not found after propagation"
fi

# -------------------------------------------------------
# Test 7: propagate.sh --dry-run does NOT modify files
# -------------------------------------------------------
echo "Test 7: propagate.sh --dry-run"

# Create another update
cat > "$HARNESS_REGISTRY_DIR/update-queue/update-002.json" <<'UEOF'
{
  "id": "update-002",
  "type": "tool_suggestion",
  "title": "Add prettier",
  "source": "scout",
  "approved_at": "2026-04-04T11:00:00Z",
  "targets": [],
  "payload": {
    "action": "add_config",
    "files": {},
    "claude_md_append": "\n## Prettier\n- Auto-format on save\n"
  }
}
UEOF

DRY_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json --dry-run --target "$TARGET_PROJ_B" 2>/dev/null)

if echo "$DRY_RESULT" | jq -e '.dry_run == true' >/dev/null 2>&1; then
    pass "--dry-run flag reported in output"
else
    fail "--dry-run flag not in output"
fi

# Project B CLAUDE.md should NOT contain "Prettier"
if grep -q "Prettier" "$TARGET_PROJ_B/CLAUDE.md" 2>/dev/null; then
    fail "--dry-run modified CLAUDE.md (should not)"
else
    pass "--dry-run did not modify CLAUDE.md"
fi

# -------------------------------------------------------
# Test 8: propagate.sh skips inaccessible target
# -------------------------------------------------------
echo "Test 8: propagate.sh skips inaccessible target"

SKIP_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json --target "/nonexistent/path/12345" 2>/dev/null)

if echo "$SKIP_RESULT" | jq -e '.results[0].status == "skipped"' >/dev/null 2>&1; then
    pass "inaccessible target marked as 'skipped'"
else
    fail "inaccessible target not handled"
fi

# -------------------------------------------------------
# Test 9: propagate.sh auto-mode payload (v5)
# -------------------------------------------------------
echo "Test 9: propagate.sh auto-mode propagation (v5)"

cat > "$HARNESS_REGISTRY_DIR/update-queue/update-003.json" <<'UEOF'
{
  "id": "update-003",
  "type": "auto_mode_update",
  "title": "Auto Mode preset for api-backend",
  "source": "scout",
  "approved_at": "2026-04-04T12:00:00Z",
  "targets": [],
  "payload": {
    "action": "update_auto_mode",
    "auto_mode": {
      "enabled": true,
      "allow": ["Read", "Glob", "Grep", "Bash(npm test*)"],
      "soft_deny": ["Bash(git push*)"]
    },
    "files": {},
    "claude_md_append": ""
  }
}
UEOF

AM_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json --target "$TARGET_PROJ_A" --update update-003 2>/dev/null)

if echo "$AM_RESULT" | jq -e '.results[0].auto_mode_propagated == true' >/dev/null 2>&1; then
    pass "auto_mode_propagated flag set"
else
    fail "auto_mode_propagated flag not set"
fi

# -------------------------------------------------------
# Test 10: propagate.sh scheduling payload (v5)
# -------------------------------------------------------
echo "Test 10: propagate.sh scheduling propagation (v5)"

cat > "$HARNESS_REGISTRY_DIR/update-queue/update-004.json" <<'UEOF'
{
  "id": "update-004",
  "type": "schedule_update",
  "title": "Add /loop preset for daily audit",
  "source": "scout",
  "approved_at": "2026-04-04T13:00:00Z",
  "targets": [],
  "payload": {
    "action": "update_schedule",
    "schedule": {
      "name": "daily-audit",
      "interval": "24h",
      "command": "/harness audit"
    },
    "files": {},
    "claude_md_append": ""
  }
}
UEOF

SCHED_RESULT=$(sh "$PROJECT_ROOT/propagator/propagate.sh" --json --target "$TARGET_PROJ_A" --update update-004 2>/dev/null)

if echo "$SCHED_RESULT" | jq -e '.results[0].schedule_propagated == true' >/dev/null 2>&1; then
    pass "schedule_propagated flag set"
else
    fail "schedule_propagated flag not set"
fi

# -------------------------------------------------------
# Test 11: propagate.sh logs to propagate-history
# -------------------------------------------------------
echo "Test 11: propagate.sh history logging"

HIST_FILE="$HARNESS_REGISTRY_DIR/metrics/propagate-history.jsonl"
if [ -f "$HIST_FILE" ]; then
    pass "propagate-history.jsonl exists"
    LINES=$(wc -l < "$HIST_FILE" | tr -d ' ')
    if [ "$LINES" -ge 1 ]; then
        pass "propagate-history has $LINES entries (>= 1)"
    else
        fail "propagate-history is empty"
    fi
else
    fail "propagate-history.jsonl not found"
fi

# -------------------------------------------------------
# Test 12: processed updates moved from queue
# -------------------------------------------------------
echo "Test 12: update-queue processing"

# update-001 was applied (non-dry-run) so should be moved to processed
if [ -f "$HARNESS_REGISTRY_DIR/update-queue/processed/update-001.json" ]; then
    pass "applied update moved to processed/"
else
    # Also acceptable: update removed from queue entirely
    if [ ! -f "$HARNESS_REGISTRY_DIR/update-queue/update-001.json" ]; then
        pass "applied update removed from queue"
    else
        fail "applied update still in queue (not processed)"
    fi
fi

# -------------------------------------------------------
# Test 13: conflict-check.md completeness
# -------------------------------------------------------
echo "Test 13: conflict-check.md completeness"

CC_FILE="$PROJECT_ROOT/propagator/conflict-check.md"

if [ -f "$CC_FILE" ]; then
    pass "conflict-check.md exists"
else
    fail "conflict-check.md not found"
fi

CC_LINES=$(wc -l < "$CC_FILE" | tr -d ' ')
if [ "$CC_LINES" -ge 50 ]; then
    pass "conflict-check.md has $CC_LINES lines (>= 50)"
else
    fail "conflict-check.md too short: $CC_LINES lines"
fi

# Check required sections
for _kw in "충돌 유형" "파일 충돌" "설정 충돌" "Auto Mode" "스케줄" "해결 전략" "출력 형식"; do
    if grep -q "$_kw" "$CC_FILE" 2>/dev/null; then
        pass "conflict-check.md contains: $_kw"
    else
        fail "conflict-check.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 14: harness-propagate.md completeness
# -------------------------------------------------------
echo "Test 14: harness-propagate.md completeness"

HP_FILE="$PROJECT_ROOT/commands/harness-propagate.md"

if [ -f "$HP_FILE" ]; then
    pass "harness-propagate.md exists"
else
    fail "harness-propagate.md not found"
fi

HP_LINES=$(wc -l < "$HP_FILE" | tr -d ' ')
if [ "$HP_LINES" -ge 80 ]; then
    pass "harness-propagate.md has $HP_LINES lines (>= 80)"
else
    fail "harness-propagate.md too short: $HP_LINES lines"
fi

# Must NOT have disable-model-invocation (stub remnant)
if grep -q "disable-model-invocation" "$HP_FILE" 2>/dev/null; then
    fail "harness-propagate.md still has disable-model-invocation (stub not replaced)"
else
    pass "harness-propagate.md no longer has disable-model-invocation"
fi

# Check required content
for _kw in "update-queue" "백업" "충돌" "전파" "dry-run" "Auto Mode" "스케줄" "에러 처리" "롤백"; do
    if grep -q "$_kw" "$HP_FILE" 2>/dev/null; then
        pass "harness-propagate.md contains: $_kw"
    else
        fail "harness-propagate.md missing: $_kw"
    fi
done

echo ""
echo "Results: $PASSED passed, $FAILED failed"

if [ "$FAILED" -gt 0 ]; then
    exit 1
fi
