# Phase 6: Propagator Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Propagator layer that takes approved harness updates from the update-queue and propagates them to multiple target projects, with conflict detection, backup, validation, and v5 Auto Mode/scheduling profile support.

**Architecture:** The Propagator reads approved updates from `~/.claude/harness-registry/update-queue/`, creates pre-propagation snapshots via `backup.sh`, runs conflict detection via `conflict-check.md` (a prompt for Claude to evaluate conflicts), then applies updates to each target project's `.claude/` directory and `CLAUDE.md`. `propagate.sh` orchestrates the full flow. The `/harness propagate` command activates the process.

**Tech Stack:** POSIX sh (propagate.sh, backup.sh), Markdown prompt (conflict-check.md, harness-propagate.md), jq for JSON, core/registry.sh for registry ops

---

## File Structure

```
propagator/
├── propagate.sh          # Main orchestrator: queue → backup → conflict-check → apply → validate → log
├── conflict-check.md     # Claude prompt: given source update + target state, detect conflicts + suggest resolution
└── backup.sh             # Pre-propagation snapshot creator (delegates to checker/snapshot.sh)

commands/
└── harness-propagate.md  # Full command implementation (replaces stub)

tests/
└── test-propagator.sh    # Phase 6 smoke tests
```

**Responsibilities:**
- `propagate.sh`: Reads update-queue, iterates targets, orchestrates backup→conflict→apply→validate per project
- `backup.sh`: Creates labeled snapshots (`snap-propagate-*`) before touching target projects
- `conflict-check.md`: AI-evaluated conflict detection prompt — given update payload + target project state, outputs conflicts and resolution options
- `harness-propagate.md`: User-facing command that invokes the propagation flow
- `test-propagator.sh`: Validates all components work correctly

---

### Task 1: propagator/backup.sh — Pre-propagation snapshot creator

**Files:**
- Create: `propagator/backup.sh`
- Test: `tests/test-propagator.sh` (first batch of tests)

This script wraps `checker/snapshot.sh create` with propagation-specific labeling and metadata. It ensures every target project gets a snapshot before any changes are applied.

- [ ] **Step 1: Write the test file header and backup tests**

Create `tests/test-propagator.sh` with the test framework and backup.sh tests:

```sh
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

# Check label contains 'propagate'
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: FAIL because `propagator/backup.sh` does not exist yet.

- [ ] **Step 3: Write propagator/backup.sh**

```sh
#!/bin/sh
# propagator/backup.sh — Create pre-propagation snapshot for a target project
# POSIX-compatible. Sources core/registry.sh. Delegates to checker/snapshot.sh.
# Usage: sh propagator/backup.sh <project_dir> [update_id]
#
# Outputs: snapshot_id on stdout
# Exit codes:
#   0 = snapshot created
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR="${1:-}"
UPDATE_ID="${2:-propagate}"

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: backup.sh <project_dir> [update_id]" >&2
    exit 2
fi

if [ ! -d "$PROJ_DIR" ]; then
    echo "ERROR: Directory not found: $PROJ_DIR" >&2
    exit 1
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Create snapshot via checker/snapshot.sh
# ---------------------------------------------------------------------------

require_registry || exit 1

LABEL="pre-propagate-${UPDATE_ID}"

# Delegate to snapshot.sh
SNAP_ID=$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$PROJ_DIR" "$LABEL")

if [ -z "$SNAP_ID" ]; then
    echo "ERROR: Failed to create propagation snapshot" >&2
    exit 1
fi

echo "$SNAP_ID"
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: All 6 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add propagator/backup.sh tests/test-propagator.sh
git commit -m "feat(phase6): add propagator/backup.sh with pre-propagation snapshot support"
```

---

### Task 2: propagator/propagate.sh — Main propagation orchestrator

**Files:**
- Create: `propagator/propagate.sh`
- Modify: `tests/test-propagator.sh` (add propagate.sh tests)

The main script reads the update-queue, iterates target projects, and for each: backs up → checks conflicts → applies update → validates → logs results. Supports `--dry-run`, `--json`, and `--target <dir>`.

- [ ] **Step 1: Add propagate.sh tests to test-propagator.sh**

Append the following tests:

```sh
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: FAIL on Test 3+ because `propagator/propagate.sh` does not exist.

- [ ] **Step 3: Write propagator/propagate.sh**

```sh
#!/bin/sh
# propagator/propagate.sh — Propagation orchestrator
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh propagator/propagate.sh [--json] [--dry-run] [--target <dir>] [--update <id>]
#
# Reads approved updates from update-queue/, applies them to target projects.
# For each target: backup → conflict-check → apply → validate → log.
#
# Exit codes:
#   0 = propagation complete (including 0 updates)
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

JSON_OUTPUT=0
DRY_RUN=0
TARGET_DIR=""
UPDATE_FILTER=""

_next=""
for _arg in "$@"; do
    if [ -n "$_next" ]; then
        case "$_next" in
            target) TARGET_DIR="$_arg" ;;
            update) UPDATE_FILTER="$_arg" ;;
        esac
        _next=""
        continue
    fi
    case "$_arg" in
        --json) JSON_OUTPUT=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --target) _next="target" ;;
        --update) _next="update" ;;
        -*) echo "Unknown flag: $_arg" >&2; exit 2 ;;
    esac
done

# ---------------------------------------------------------------------------
# Collect updates from queue
# ---------------------------------------------------------------------------

require_registry || exit 1

QUEUE_DIR="$HARNESS_REGISTRY_DIR/update-queue"
mkdir -p "$QUEUE_DIR/processed"

UPDATES=""
UPDATE_COUNT=0

if [ -n "$UPDATE_FILTER" ]; then
    # Single update by ID
    _ufile="$QUEUE_DIR/${UPDATE_FILTER}.json"
    if [ -f "$_ufile" ]; then
        UPDATES="$_ufile"
        UPDATE_COUNT=1
    fi
else
    # All pending updates
    for _ufile in "$QUEUE_DIR"/*.json; do
        [ -f "$_ufile" ] || continue
        if [ -z "$UPDATES" ]; then
            UPDATES="$_ufile"
        else
            UPDATES="$UPDATES
$_ufile"
        fi
        UPDATE_COUNT=$((UPDATE_COUNT + 1))
    done
fi

# ---------------------------------------------------------------------------
# No updates → report and exit
# ---------------------------------------------------------------------------

if [ "$UPDATE_COUNT" -eq 0 ]; then
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        cat <<'EMPTY_EOF'
{"total_updates":0,"results":[],"message":"update-queue is empty"}
EMPTY_EOF
    else
        echo "update-queue is empty. Nothing to propagate."
    fi
    exit 0
fi

# ---------------------------------------------------------------------------
# Resolve targets: from --target flag or from update's targets array
# ---------------------------------------------------------------------------

_resolve_targets() {
    # $1 = update JSON file
    if [ -n "$TARGET_DIR" ]; then
        echo "$TARGET_DIR"
        return
    fi
    # Read targets from update JSON
    _targets=$(jq -r '.targets[]? // empty' "$1" 2>/dev/null)
    if [ -n "$_targets" ]; then
        echo "$_targets"
    fi
}

# ---------------------------------------------------------------------------
# Deep-merge JSON helper (simple: merge top-level keys, concat arrays)
# ---------------------------------------------------------------------------

_deep_merge_json() {
    # $1 = base JSON file
    # $2 = overlay JSON string
    # Outputs merged JSON to stdout
    _base_file="$1"
    _overlay="$2"
    if [ ! -f "$_base_file" ]; then
        echo "$_overlay"
        return
    fi
    python3 -c "
import json, sys

def deep_merge(base, overlay):
    for k, v in overlay.items():
        if k in base and isinstance(base[k], dict) and isinstance(v, dict):
            deep_merge(base[k], v)
        elif k in base and isinstance(base[k], list) and isinstance(v, list):
            seen = set()
            merged = []
            for item in base[k] + v:
                s = json.dumps(item, sort_keys=True) if isinstance(item, (dict, list)) else str(item)
                if s not in seen:
                    seen.add(s)
                    merged.append(item)
            base[k] = merged
        else:
            base[k] = v
    return base

base = json.load(open('$_base_file'))
overlay = json.loads('''$_overlay''')
print(json.dumps(deep_merge(base, overlay), indent=2, ensure_ascii=False))
" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Apply a single update to a single target project
# ---------------------------------------------------------------------------

_apply_update() {
    # $1 = update JSON file path
    # $2 = target project dir
    # $3 = dry_run (0 or 1)
    # Outputs: JSON result line

    _ufile="$1"
    _tdir="$2"
    _dry="$3"
    _uid=$(jq -r '.id' "$_ufile" 2>/dev/null)
    _utitle=$(jq -r '.title // "unknown"' "$_ufile" 2>/dev/null)
    _utype=$(jq -r '.type // "unknown"' "$_ufile" 2>/dev/null)

    # --- Check target accessibility ---
    if [ ! -d "$_tdir" ]; then
        echo "{\"update_id\":\"$_uid\",\"target\":\"$_tdir\",\"status\":\"skipped\",\"reason\":\"directory not found\"}"
        return
    fi

    _tdir="$(cd "$_tdir" && pwd)"

    # --- Backup (unless dry-run) ---
    _snap_id=""
    if [ "$_dry" -eq 0 ]; then
        _snap_id=$(sh "$SCRIPT_DIR/backup.sh" "$_tdir" "$_uid" 2>/dev/null || echo "")
    fi

    # --- Read payload ---
    _action=$(jq -r '.payload.action // "add_config"' "$_ufile" 2>/dev/null)
    _am_propagated="false"
    _sched_propagated="false"

    if [ "$_dry" -eq 0 ]; then
        # --- Apply file changes ---
        _file_keys=$(jq -r '.payload.files // {} | keys[]' "$_ufile" 2>/dev/null || true)
        for _fkey in $_file_keys; do
            _merge_strategy=$(jq -r ".payload.files[\"$_fkey\"].merge_strategy // \"overwrite\"" "$_ufile" 2>/dev/null)
            _content=$(jq -r ".payload.files[\"$_fkey\"].content" "$_ufile" 2>/dev/null)

            _target_file="$_tdir/$_fkey"
            mkdir -p "$(dirname "$_target_file")"

            if [ "$_merge_strategy" = "deep_merge" ] && [ -f "$_target_file" ]; then
                _merged=$(_deep_merge_json "$_target_file" "$_content")
                printf '%s\n' "$_merged" > "$_target_file"
            else
                printf '%s\n' "$_content" > "$_target_file"
            fi
        done

        # --- Append to CLAUDE.md ---
        _md_append=$(jq -r '.payload.claude_md_append // ""' "$_ufile" 2>/dev/null)
        if [ -n "$_md_append" ]; then
            printf '%s' "$_md_append" >> "$_tdir/CLAUDE.md"
        fi

        # --- Auto Mode update (v5) ---
        _has_am=$(jq -e '.payload.auto_mode' "$_ufile" >/dev/null 2>&1 && echo "1" || echo "0")
        if [ "$_has_am" = "1" ]; then
            _am_propagated="true"
            _am_json=$(jq '.payload.auto_mode' "$_ufile" 2>/dev/null)
            mkdir -p "$HARNESS_REGISTRY_DIR/auto-mode/type-presets"
            printf '%s\n' "$_am_json" > "$HARNESS_REGISTRY_DIR/auto-mode/type-presets/${_uid}.json"
        fi

        # --- Schedule update (v5) ---
        _has_sched=$(jq -e '.payload.schedule' "$_ufile" >/dev/null 2>&1 && echo "1" || echo "0")
        if [ "$_has_sched" = "1" ]; then
            _sched_propagated="true"
            _sched_json=$(jq '.payload.schedule' "$_ufile" 2>/dev/null)
            mkdir -p "$HARNESS_REGISTRY_DIR/schedules/type-presets"
            printf '%s\n' "$_sched_json" > "$HARNESS_REGISTRY_DIR/schedules/type-presets/${_uid}.json"
        fi

        # --- Move to processed ---
        mv "$_ufile" "$QUEUE_DIR/processed/$(basename "$_ufile")" 2>/dev/null || true
    fi

    # --- Build result ---
    _result="{\"update_id\":\"$_uid\",\"title\":\"$_utitle\",\"type\":\"$_utype\",\"target\":\"$_tdir\",\"status\":\"applied\""
    [ -n "$_snap_id" ] && _result="$_result,\"snapshot_id\":\"$_snap_id\""
    [ "$_am_propagated" = "true" ] && _result="$_result,\"auto_mode_propagated\":true"
    [ "$_sched_propagated" = "true" ] && _result="$_result,\"schedule_propagated\":true"
    if [ "$_dry" -eq 1 ]; then
        _result="{\"update_id\":\"$_uid\",\"title\":\"$_utitle\",\"type\":\"$_utype\",\"target\":\"$_tdir\",\"status\":\"would_apply\""
        [ "$_am_propagated" = "false" ] && _has_am=$(jq -e '.payload.auto_mode' "$_ufile" >/dev/null 2>&1 && echo "1" || echo "0")
        [ "$_has_am" = "1" ] && _result="$_result,\"auto_mode_propagated\":true"
        _has_sched_dry=$(jq -e '.payload.schedule' "$_ufile" >/dev/null 2>&1 && echo "1" || echo "0")
        [ "$_has_sched_dry" = "1" ] && _result="$_result,\"schedule_propagated\":true"
    fi
    _result="$_result}"
    echo "$_result"
}

# ---------------------------------------------------------------------------
# Main loop: iterate updates × targets
# ---------------------------------------------------------------------------

ALL_RESULTS=""
_ts="$(_utc_timestamp)"

echo "$UPDATES" | while IFS= read -r _ufile; do
    [ -f "$_ufile" ] || continue

    _targets=$(_resolve_targets "$_ufile")

    if [ -z "$_targets" ]; then
        _uid=$(jq -r '.id' "$_ufile" 2>/dev/null)
        echo "{\"update_id\":\"$_uid\",\"status\":\"skipped\",\"reason\":\"no targets\"}"
        continue
    fi

    echo "$_targets" | while IFS= read -r _tdir; do
        [ -n "$_tdir" ] || continue
        _apply_update "$_ufile" "$_tdir" "$DRY_RUN"
    done
done > /tmp/_propagate_results_$$

RESULT_LINES=$(cat /tmp/_propagate_results_$$ 2>/dev/null || echo "")
rm -f /tmp/_propagate_results_$$

RESULT_COUNT=$(echo "$RESULT_LINES" | grep -c '.' 2>/dev/null || echo "0")

# ---------------------------------------------------------------------------
# Log to history (unless dry-run)
# ---------------------------------------------------------------------------

if [ "$DRY_RUN" -eq 0 ] && [ "$RESULT_COUNT" -gt 0 ]; then
    mkdir -p "$HARNESS_REGISTRY_DIR/metrics"
    _applied=$(echo "$RESULT_LINES" | grep -c '"status":"applied"' 2>/dev/null || echo "0")
    _skipped=$(echo "$RESULT_LINES" | grep -c '"status":"skipped"' 2>/dev/null || echo "0")
    _hist="{\"timestamp\":\"$_ts\",\"total_updates\":$UPDATE_COUNT,\"applied\":$_applied,\"skipped\":$_skipped}"
    printf '%s\n' "$_hist" >> "$HARNESS_REGISTRY_DIR/metrics/propagate-history.jsonl"
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" -eq 1 ]; then
    _results_array="["
    _first=1
    while IFS= read -r _line; do
        [ -n "$_line" ] || continue
        if [ "$_first" -eq 1 ]; then
            _results_array="$_results_array$_line"
            _first=0
        else
            _results_array="$_results_array,$_line"
        fi
    done <<RESULT_INPUT
$RESULT_LINES
RESULT_INPUT
    _results_array="$_results_array]"

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '{"dry_run":true,"total_updates":%d,"results":%s}\n' "$UPDATE_COUNT" "$_results_array"
    else
        printf '{"total_updates":%d,"results":%s}\n' "$UPDATE_COUNT" "$_results_array"
    fi
else
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Propagation Report"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "  Mode: DRY-RUN (no changes applied)"
    fi
    echo "  Updates: $UPDATE_COUNT"
    echo ""
    echo "$RESULT_LINES" | while IFS= read -r _line; do
        [ -n "$_line" ] || continue
        _uid=$(echo "$_line" | python3 -c "import sys,json; print(json.load(sys.stdin).get('update_id','?'))" 2>/dev/null || echo "?")
        _status=$(echo "$_line" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo "?")
        _target=$(echo "$_line" | python3 -c "import sys,json; print(json.load(sys.stdin).get('target','?'))" 2>/dev/null || echo "?")
        printf '  [%s] %s → %s\n' "$_status" "$_uid" "$_target"
    done
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
fi
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: All tests through Test 12 PASS.

- [ ] **Step 5: Commit**

```bash
git add propagator/propagate.sh tests/test-propagator.sh
git commit -m "feat(phase6): add propagator/propagate.sh — main propagation orchestrator with v5 auto-mode/schedule support"
```

---

### Task 3: propagator/conflict-check.md — Conflict detection prompt

**Files:**
- Create: `propagator/conflict-check.md`
- Modify: `tests/test-propagator.sh` (add conflict-check tests)

This is a Markdown prompt that Claude uses to evaluate whether an update conflicts with a target project's existing configuration. It outputs a structured conflict report.

- [ ] **Step 1: Add conflict-check tests to test-propagator.sh**

Append:

```sh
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: FAIL on Test 13 because `conflict-check.md` does not exist.

- [ ] **Step 3: Write propagator/conflict-check.md**

```markdown
# Conflict Check — 전파 충돌 감지

승인된 업데이트를 대상 프로젝트에 적용하기 전에, 기존 설정과의 충돌 여부를 분석한다.
이 프롬프트는 propagate.sh에서 Claude에게 호출될 때 사용된다.

## 입력

다음 데이터가 컨텍스트로 제공된다:

1. **업데이트 페이로드** — `update-queue/*.json`의 payload 객체
2. **대상 프로젝트 현재 상태**:
   - `CLAUDE.md` 내용
   - `.claude/settings.json` (존재 시)
   - `.claude/hooks/` 목록 (존재 시)
   - `.claude/commands/` 목록 (존재 시)
   - `.claude/agents/` 목록 (존재 시)
   - `.claude/rules/` 목록 (존재 시)

## 충돌 유형

### 1. 파일 충돌
- 업데이트가 수정하려는 파일이 이미 사용자 커스텀 설정을 포함
- 같은 파일에 대해 여러 업데이트가 동시에 대기 중
- 파일 인코딩/형식 불일치

**감지 방법:**
- 페이로드의 `files` 키와 대상 프로젝트의 기존 파일 비교
- `merge_strategy`가 `overwrite`인데 대상 파일에 사용자 커스텀 내용 존재 → 충돌

### 2. 설정 충돌
- `permissions.deny`에 이미 등록된 패턴과 업데이트의 `permissions.allow`가 모순
- 훅 이벤트 중복 (같은 이벤트에 여러 훅 등록)
- 가드레일 규칙 충돌 (새 규칙이 기존 규칙과 모순)

**감지 방법:**
- `settings.json`의 `permissions.deny` ↔ 업데이트 `permissions.allow` 교차 검사
- 훅 `event` 필드 중복 확인
- 가드레일 `condition` 겹침 확인

### 3. Auto Mode 충돌 (v5)
- 대상 프로젝트가 이미 Auto Mode 설정을 보유하고 업데이트가 다른 규칙을 제안
- `allow` 목록과 `soft_deny` 목록 사이의 모순
- 대상 프로젝트의 플랜(Free/Pro/Team)이 Auto Mode를 지원하지 않음

**감지 방법:**
- 기존 Auto Mode 프리셋과 업데이트 Auto Mode 설정 비교
- `plan-capabilities/capability-map.json`에서 Auto Mode 가용성 확인
- `allow` ∩ `soft_deny` 교집합 확인 → 비어 있어야 정상

### 4. 스케줄 충돌 (v5)
- 같은 이름의 /loop 프리셋이 이미 존재하고 내용이 다름
- 스케줄 간격이 비용 상한을 초과
- Desktop Scheduled Tasks와 /loop 프리셋의 중복

**감지 방법:**
- `schedules/type-presets/` 내 같은 이름 파일 존재 여부
- 기존 스케줄 + 신규 스케줄의 총 예상 비용 계산

### 5. 의존성 충돌
- 업데이트가 요구하는 도구/MCP 서버가 대상 프로젝트에 설치되지 않음
- 버전 호환성 문제

**감지 방법:**
- 페이로드의 `dependencies` 필드와 대상 프로젝트 `package.json`/`requirements.txt` 비교

## 해결 전략

각 충돌에 대해 다음 옵션을 제시:

| 전략 | 설명 | 적용 조건 |
|------|------|----------|
| **deep_merge** | 기존 설정과 신규 설정을 깊은 병합 | 설정 파일 (JSON) |
| **append** | 기존 내용 뒤에 추가 | CLAUDE.md, 규칙 파일 |
| **overwrite** | 기존 내용을 신규로 대체 (스냅샷 필수) | 명시적 사용자 승인 시 |
| **skip** | 해당 항목 적용 생략 | 충돌 해소 불가 시 |
| **manual** | 사용자에게 수동 병합 요청 | 복잡한 충돌 시 |

## 출력 형식

```json
{
  "update_id": "update-001",
  "target_project": "/path/to/project",
  "conflicts": [
    {
      "type": "settings_conflict",
      "severity": "warning",
      "description": "permissions.allow에 'Bash(npm test*)'가 있으나 deny에 'Bash(npm*)'가 존재",
      "file": ".claude/settings.json",
      "resolution": "deep_merge",
      "resolution_detail": "deny 규칙이 더 구체적인 allow보다 우선하므로 사용자 확인 필요"
    }
  ],
  "conflict_count": 1,
  "can_auto_resolve": false,
  "recommendation": "사용자에게 deny 규칙 검토 요청"
}
```

## 충돌 없음 시

```json
{
  "update_id": "update-001",
  "target_project": "/path/to/project",
  "conflicts": [],
  "conflict_count": 0,
  "can_auto_resolve": true,
  "recommendation": "충돌 없음 — 즉시 적용 가능"
}
```

## 주의사항

- 충돌 감지는 **보수적**으로 수행: 의심스러우면 충돌로 보고
- 사용자 커스텀 설정(`custom-rules/`, 수동 편집된 CLAUDE.md 섹션)은 절대 자동 덮어쓰지 않음
- 스냅샷이 이미 생성되었으므로 롤백 가능함을 결과에 명시
- Auto Mode 충돌은 `acceptEdits` 폴백을 항상 제시
- 스케줄 충돌은 기존 스케줄 유지를 기본으로 제시
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: All 20 tests through Test 13 PASS.

- [ ] **Step 5: Commit**

```bash
git add propagator/conflict-check.md tests/test-propagator.sh
git commit -m "feat(phase6): add propagator/conflict-check.md — conflict detection prompt with v5 auto-mode/schedule support"
```

---

### Task 4: commands/harness-propagate.md — Full command implementation

**Files:**
- Modify: `commands/harness-propagate.md` (replace stub)
- Modify: `tests/test-propagator.sh` (add command tests)

- [ ] **Step 1: Add harness-propagate tests to test-propagator.sh**

Append:

```sh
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: FAIL because harness-propagate.md is still a stub.

- [ ] **Step 3: Replace commands/harness-propagate.md with full implementation**

```markdown
---
name: harness-propagate
description: 승인된 하네스 업데이트를 다른 프로젝트에 전파합니다.
---

# /harness propagate

update-queue에 대기 중인 승인된 업데이트를 선택한 대상 프로젝트에 전파한다.
각 대상에 대해 백업 → 충돌 감지 → 적용 → 검증 순서로 진행한다.

## 사용법
```
/harness propagate [--target <dir>] [--update <id>] [--dry-run] [--verbose] [--json]
```

## 인자
- `--target <dir>`: 특정 프로젝트 디렉토리에만 전파 (미지정 시 업데이트의 targets 사용)
- `--update <id>`: 특정 업데이트만 전파 (미지정 시 전체 대기열)
- `--dry-run`: 실제 변경 없이 전파 계획만 출력
- `--verbose`: 상세 로그 출력
- `--json`: JSON 형식 출력

## 실행 흐름

### Step 1: update-queue 확인

`~/.claude/harness-registry/update-queue/`에서 승인된 업데이트를 수집한다.

```bash
UPDATES=$(ls update-queue/*.json)
```

**0건인 경우:** "update-queue is empty. Nothing to propagate." 출력 후 정상 종료.

### Step 2: 대상 프로젝트 결정

`--target`이 지정되면 해당 디렉토리만 대상으로 한다.
미지정 시 각 업데이트의 `targets` 배열에 나열된 프로젝트를 대상으로 한다.
대상이 없으면 해당 업데이트를 건너뛴다.

### Step 3: 전파 실행 (대상별)

각 대상 프로젝트에 대해 순차 실행:

#### 3-1. 백업

```bash
SNAP_ID=$(sh propagator/backup.sh "$TARGET_DIR" "$UPDATE_ID")
```

대상 프로젝트의 현재 하네스 파일 + 레지스트리 상태를 스냅샷으로 저장한다.
문제 발생 시 `/harness rollback $SNAP_ID`로 복원 가능.

#### 3-2. 충돌 감지

`propagator/conflict-check.md` 프롬프트를 사용하여 업데이트 페이로드와 대상 프로젝트의
기존 설정 사이의 충돌을 감지한다.

**충돌 유형:**
| 유형 | 예시 |
|------|------|
| 파일 충돌 | 같은 설정 파일에 서로 다른 값 |
| 설정 충돌 | allow/deny 규칙 모순 |
| Auto Mode 충돌 | 기존 Auto Mode 규칙과 신규 규칙 불일치 |
| 스케줄 충돌 | 같은 이름의 /loop 프리셋 존재 |

**충돌 발견 시:** 사용자에게 해결 옵션 제시 (deep_merge / overwrite / skip / manual).

#### 3-3. 적용

승인된 페이로드를 대상 프로젝트에 적용:

- **파일 변경**: `payload.files` 맵의 각 파일을 `merge_strategy`에 따라 적용
  - `deep_merge`: 기존 JSON과 깊은 병합 (배열 중복 제거, 딕셔너리 재귀 병합)
  - `overwrite`: 기존 내용 덮어쓰기
  - `append`: 기존 내용 뒤에 추가
- **CLAUDE.md 추가**: `payload.claude_md_append` 내용을 CLAUDE.md 끝에 추가
- **Auto Mode 업데이트** (v5): `payload.auto_mode` 설정을 레지스트리에 저장
- **스케줄 업데이트** (v5): `payload.schedule` 프리셋을 레지스트리에 저장

#### 3-4. 검증

적용 결과를 검증:
- 변경된 파일의 JSON 유효성 검사
- CLAUDE.md 존재 확인
- Auto Mode 규칙의 allow/soft_deny 무모순 확인

### Step 4: 완료 처리

- 적용 완료된 업데이트를 `update-queue/processed/`로 이동
- 전파 이력을 `metrics/propagate-history.jsonl`에 기록
- 보고서 출력

## 출력 형식

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Propagation Report
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Updates: 2
  
  [applied] update-001 → /path/to/project-a
    📸 Snapshot: 20260404-143000-pre-propagate-update-001
    ✅ CLAUDE.md updated
    ✅ settings.json deep-merged
    
  [applied] update-002 → /path/to/project-a
    📸 Snapshot: 20260404-143001-pre-propagate-update-002
    ✅ Auto Mode preset saved
    ✅ Schedule preset saved
    
  [skipped] update-001 → /path/to/project-b
    ⚠️ Directory not found
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Applied: 2 / Skipped: 1
  롤백: /harness rollback <snapshot_id>
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## update-queue 항목 형식

```json
{
  "id": "update-001",
  "type": "tool_suggestion",
  "title": "Add eslint configuration",
  "source": "scout",
  "approved_at": "2026-04-04T10:00:00Z",
  "targets": ["/path/to/project-a", "/path/to/project-b"],
  "payload": {
    "action": "add_config",
    "files": {
      ".claude/settings.json": {
        "merge_strategy": "deep_merge",
        "content": {"permissions": {"allow": ["Read"]}}
      }
    },
    "claude_md_append": "\n## ESLint\n- Run eslint before committing\n",
    "auto_mode": null,
    "schedule": null
  }
}
```

## dry-run 모드

`--dry-run` 지정 시:
- 백업/적용/이동을 수행하지 않음
- 충돌 감지는 정상 실행
- 각 업데이트가 적용될 경우의 변경 사항을 미리 보여줌

## Auto Mode 전파 (v5)

업데이트에 `payload.auto_mode`가 포함된 경우:
- Auto Mode 설정(allow/soft_deny/환경 변수)을 대상 프로젝트에 전파
- `auto-mode/type-presets/`에 프리셋 저장
- 대상 플랜이 Auto Mode를 지원하지 않으면 경고 + `acceptEdits` 폴백 안내

## 스케줄 전파 (v5)

업데이트에 `payload.schedule`이 포함된 경우:
- /loop 프리셋을 `schedules/type-presets/`에 저장
- Desktop Scheduled Tasks 안내 포함
- 기존 같은 이름 프리셋이 있으면 충돌 보고

## 에러 처리

| 상황 | 대응 |
|------|------|
| update-queue 비어 있음 | 정상 종료, "Nothing to propagate" 메시지 |
| 대상 디렉토리 접근 불가 | 해당 프로젝트 스킵 + 경고 로그, 나머지 계속 |
| 백업 실패 | 해당 프로젝트 전파 중단 + 에러 보고 |
| JSON 파싱 실패 | 해당 업데이트 스킵 + 에러 보고 |
| 충돌 감지됨 (자동 해결 불가) | 사용자에게 해결 옵션 제시, 승인 대기 |
| 레지스트리 잠금 실패 | 3회 재시도 후 스킵 + 경고 |

## 롤백

전파 후 문제 발견 시:
```
/harness rollback <snapshot_id>
```
백업 시 생성된 스냅샷으로 대상 프로젝트를 전파 이전 상태로 복원.

## 연관 커맨드
- `/harness scout` — 업데이트 탐색 (update-queue에 항목 추가)
- `/harness rollback` — 전파 이전 상태로 복원
- `/harness audit` — 현재 하네스 상태 감사
- `/harness auto-mode` — Auto Mode 설정 관리
- `/harness schedule` — 스케줄 프리셋 관리
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: All tests through Test 14 PASS.

- [ ] **Step 5: Commit**

```bash
git add commands/harness-propagate.md tests/test-propagator.sh
git commit -m "feat(phase6): implement /harness propagate command (replace stub)"
```

---

### Task 5: Final test suite + summary line

**Files:**
- Modify: `tests/test-propagator.sh` (add summary output)

- [ ] **Step 1: Append summary block to test-propagator.sh**

Append at the very end of the file:

```sh
# -------------------------------------------------------
# Summary
# -------------------------------------------------------

echo ""
echo "Results: $PASSED passed, $FAILED failed"

if [ "$FAILED" -gt 0 ]; then
    exit 1
fi
```

- [ ] **Step 2: Run full test suite**

Run: `sh tests/test-propagator.sh 2>&1`
Expected: All tests PASS with summary "Results: N passed, 0 failed"

- [ ] **Step 3: Run ALL test suites to verify no regressions**

Run: `for t in tests/test-*.sh; do echo "--- $t ---"; sh "$t" 2>&1 | tail -1; done`
Expected: All 12 suites pass.

- [ ] **Step 4: Update PROGRESS.md**

Add Phase 6 산출물 section and update status:
- Change Phase 6 line from ❌ to ✅
- Add Phase 6 산출물 list
- Update 마지막 세션 and 다음 할 일

- [ ] **Step 5: Commit**

```bash
git add tests/test-propagator.sh PROGRESS.md
git commit -m "feat(phase6): complete Phase 6 — propagator with backup, conflict-check, v5 auto-mode/schedule support"
```
