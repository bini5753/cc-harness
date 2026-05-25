#!/bin/sh
# core/registry.sh — Harness Registry read/write/init/snapshot utilities
# POSIX-compatible. Intended to be sourced: . core/registry.sh
# All JSON processing uses jq.

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------
HARNESS_REGISTRY_DIR="${HARNESS_REGISTRY_DIR:-$HOME/.claude/harness-registry}"
SCHEMA_VERSION="1.0.0"
HARNESS_VERSION="0.1.0"
LOCK_TIMEOUT=3
LOCK_RETRIES=3

# ---------------------------------------------------------------------------
# Dependency checks
# ---------------------------------------------------------------------------

check_jq() {
    if ! command -v jq >/dev/null 2>&1; then
        echo "ERROR: jq is not installed." >&2
        echo "  macOS:  brew install jq" >&2
        echo "  Ubuntu: sudo apt-get install jq" >&2
        echo "  Other:  https://stedolan.github.io/jq/download/" >&2
        return 1
    fi
    return 0
}

check_python3() {
    if ! command -v python3 >/dev/null 2>&1; then
        echo "ERROR: python3 is not installed." >&2
        echo "  macOS:  brew install python3" >&2
        echo "  Ubuntu: sudo apt-get install python3" >&2
        return 1
    fi
    return 0
}

check_dependencies() {
    _dep_ok=0
    check_jq || _dep_ok=1
    check_python3 || _dep_ok=1
    return $_dep_ok
}

# ---------------------------------------------------------------------------
# Registry paths
# ---------------------------------------------------------------------------

registry_dir() {
    echo "$HARNESS_REGISTRY_DIR"
}

registry_file() {
    # $1 = relative path inside registry dir
    echo "$HARNESS_REGISTRY_DIR/$1"
}

# ---------------------------------------------------------------------------
# Registry existence
# ---------------------------------------------------------------------------

registry_exists() {
    [ -d "$HARNESS_REGISTRY_DIR" ] && [ -f "$HARNESS_REGISTRY_DIR/schema-version.json" ]
}

require_registry() {
    if ! registry_exists; then
        echo "ERROR: Harness Registry not found at $HARNESS_REGISTRY_DIR" >&2
        echo "  Run 'registry_init' or '/harness init' first." >&2
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# File locking
# ---------------------------------------------------------------------------

_lock_file() {
    # $1 = path to the file being locked
    echo "$HARNESS_REGISTRY_DIR/.locks/$(echo "$1" | sed 's|/|_|g').lock"
}

# _has_flock: returns 0 if flock is available
_has_flock() {
    command -v flock >/dev/null 2>&1
}

registry_write_locked() {
    # $1 = target file (absolute or relative to registry)
    # $2 = content to write (JSON string)
    #
    # Uses flock when available (Linux). Falls back to simple write on macOS.
    # Retries up to LOCK_RETRIES times with LOCK_TIMEOUT seconds sleep.
    # Returns 0 on success, 1 on failure.

    _target="$1"
    _content="$2"

    if [ -z "$_target" ] || [ -z "$_content" ]; then
        echo "ERROR: registry_write_locked requires target file and content" >&2
        return 1
    fi

    # Ensure .locks directory exists
    mkdir -p "$HARNESS_REGISTRY_DIR/.locks"

    _lockfile="$(_lock_file "$_target")"
    _attempt=0

    if _has_flock; then
        # flock-based locking (Linux)
        while [ "$_attempt" -lt "$LOCK_RETRIES" ]; do
            _attempt=$((_attempt + 1))
            if flock -w "$LOCK_TIMEOUT" "$_lockfile" sh -c "printf '%s\n' \"\$1\" > \"\$2\"" _ "$_content" "$_target" 2>/dev/null; then
                return 0
            fi
            if [ "$_attempt" -lt "$LOCK_RETRIES" ]; then
                echo "WARNING: Lock attempt $_attempt/$LOCK_RETRIES failed for $_target, retrying in ${LOCK_TIMEOUT}s..." >&2
                sleep "$LOCK_TIMEOUT"
            fi
        done
        echo "WARNING: Failed to acquire lock for $_target after $LOCK_RETRIES attempts" >&2
        return 1
    else
        # Fallback: simple write (macOS where flock may not exist)
        while [ "$_attempt" -lt "$LOCK_RETRIES" ]; do
            _attempt=$((_attempt + 1))
            if printf '%s\n' "$_content" > "$_target" 2>/dev/null; then
                return 0
            fi
            if [ "$_attempt" -lt "$LOCK_RETRIES" ]; then
                echo "WARNING: Write attempt $_attempt/$LOCK_RETRIES failed for $_target, retrying in ${LOCK_TIMEOUT}s..." >&2
                sleep "$LOCK_TIMEOUT"
            fi
        done
        echo "WARNING: Failed to write $_target after $LOCK_RETRIES attempts" >&2
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Read operations
# ---------------------------------------------------------------------------

registry_read() {
    # $1 = relative path inside registry dir
    # Prints the raw file contents to stdout
    _file="$HARNESS_REGISTRY_DIR/$1"
    if [ ! -f "$_file" ]; then
        echo "ERROR: File not found: $_file" >&2
        return 1
    fi
    cat "$_file"
}

registry_read_json() {
    # $1 = relative path inside registry dir
    # $2 = jq filter (default ".")
    _file="$HARNESS_REGISTRY_DIR/$1"
    _filter="${2:-.}"
    if [ ! -f "$_file" ]; then
        echo "ERROR: File not found: $_file" >&2
        return 1
    fi
    jq "$_filter" "$_file"
}

# ---------------------------------------------------------------------------
# Metrics (append-only JSONL, no locking needed)
# ---------------------------------------------------------------------------

registry_append_metric() {
    # $1 = relative path inside metrics/ (e.g. "my-project/2026-04-03.jsonl")
    # $2 = single-line JSON string to append
    _metric_file="$HARNESS_REGISTRY_DIR/metrics/$1"
    _metric_dir="$(dirname "$_metric_file")"
    mkdir -p "$_metric_dir"
    printf '%s\n' "$2" >> "$_metric_file"
}

# ---------------------------------------------------------------------------
# Utility: UTC ISO timestamp
# ---------------------------------------------------------------------------

_utc_timestamp() {
    # Produce UTC ISO 8601 timestamp
    # Try GNU date first, then fall back to python3
    if date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null; then
        return 0
    fi
    python3 -c "from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Registry initialization
# ---------------------------------------------------------------------------

registry_init() {
    # Idempotent: skips if registry already exists
    if registry_exists; then
        echo "INFO: Harness Registry already exists at $HARNESS_REGISTRY_DIR" >&2
        return 0
    fi

    check_jq || return 1

    _ts="$(_utc_timestamp)"

    echo "Initializing Harness Registry at $HARNESS_REGISTRY_DIR ..."

    # --- Create directories ---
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

    # --- 1. schema-version.json ---
    cat > "$HARNESS_REGISTRY_DIR/schema-version.json" <<SCHEMA_EOF
{
  "schema_version": "$SCHEMA_VERSION",
  "created_at": "$_ts",
  "last_migrated_at": null,
  "harness_version": "$HARNESS_VERSION"
}
SCHEMA_EOF

    # --- 2. current-stack.json ---
    cat > "$HARNESS_REGISTRY_DIR/current-stack.json" <<STACK_EOF
{
  "projects": [],
  "last_updated": "$_ts"
}
STACK_EOF

    # --- 3. guardrails/global-rules.json (R01-R07) ---
    cat > "$HARNESS_REGISTRY_DIR/guardrails/global-rules.json" <<'RULES_EOF'
{
  "version": "1.0.0",
  "rules": [
    {
      "id": "R01-context-budget",
      "event": "SessionStart",
      "action": "warn",
      "severity": "medium",
      "description": "CLAUDE.md + rules consume more than 5% of context budget"
    },
    {
      "id": "R02-mcp-budget",
      "event": "SessionStart",
      "action": "warn",
      "severity": "medium",
      "description": "MCP schema consumes more than 5% of context budget"
    },
    {
      "id": "R03-injection-scan",
      "event": "PreToolUse",
      "action": "block",
      "severity": "critical",
      "description": "Prompt injection pattern detected in tool input"
    },
    {
      "id": "R04-runaway-guard",
      "event": "PreToolUse",
      "action": "warn",
      "severity": "high",
      "description": "Consecutive tool calls exceed threshold (runaway loop)"
    },
    {
      "id": "R05-dangerous-command",
      "event": "PreToolUse(Bash)",
      "action": "block",
      "severity": "critical",
      "description": "Dangerous command detected (rm -rf, git push --force, etc.)"
    },
    {
      "id": "R06-auto-mode-config",
      "event": "SessionStart",
      "action": "warn",
      "severity": "high",
      "description": "Auto Mode enabled but no harness environment configured"
    },
    {
      "id": "R07-loop-budget",
      "event": "PreToolUse",
      "action": "warn",
      "severity": "medium",
      "description": "/loop cost exceeds configured threshold"
    }
  ]
}
RULES_EOF

    # --- 4. security/injection-patterns.json ---
    cat > "$HARNESS_REGISTRY_DIR/security/injection-patterns.json" <<'SEC_PATTERNS_EOF'
{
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
}
SEC_PATTERNS_EOF

    # --- 5. security/trusted-sources.json ---
    cat > "$HARNESS_REGISTRY_DIR/security/trusted-sources.json" <<'SEC_SOURCES_EOF'
{
  "version": "1.0.0",
  "sources": []
}
SEC_SOURCES_EOF

    # --- 6. security/audit-log.jsonl (empty) ---
    touch "$HARNESS_REGISTRY_DIR/security/audit-log.jsonl"

    # --- 7. auto-mode/defaults-cache.json ---
    cat > "$HARNESS_REGISTRY_DIR/auto-mode/defaults-cache.json" <<'AUTOMODE_EOF'
{
  "version": "1.0.0",
  "defaults": null,
  "note": "Cached output of 'claude auto-mode defaults'. Refreshed by auto-mode-generator."
}
AUTOMODE_EOF

    # --- 8. plan-capabilities/capability-map.json ---
    cat > "$HARNESS_REGISTRY_DIR/plan-capabilities/capability-map.json" <<'PLANMAP_EOF'
{
  "version": "1.0.0",
  "detected_plan": null,
  "capabilities": {
    "auto_mode": "team",
    "code_review": "team",
    "cloud_tasks": "pro",
    "agent_teams": "max",
    "computer_use": "max"
  }
}
PLANMAP_EOF

    # --- 9. changelog.md ---
    cat > "$HARNESS_REGISTRY_DIR/changelog.md" <<CHANGELOG_EOF
# cc-harness Changelog

## [$HARNESS_VERSION] - $_ts

- Initial registry created
- Schema version: $SCHEMA_VERSION
CHANGELOG_EOF

    echo "Harness Registry initialized successfully."
    return 0
}

# ---------------------------------------------------------------------------
# Schema check
# ---------------------------------------------------------------------------

registry_check_schema() {
    # Verifies that the current registry schema version matches SCHEMA_VERSION.
    # Returns 0 if match, 1 if mismatch or missing.
    require_registry || return 1

    _current="$(jq -r '.schema_version' "$HARNESS_REGISTRY_DIR/schema-version.json" 2>/dev/null)"
    if [ "$_current" = "$SCHEMA_VERSION" ]; then
        return 0
    else
        echo "WARNING: Schema version mismatch — registry=$_current expected=$SCHEMA_VERSION" >&2
        echo "  Run '/harness migrate' or registry migration to update." >&2
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Snapshots
# ---------------------------------------------------------------------------

registry_snapshot() {
    # $1 = label (default "manual")
    # Creates a timestamped snapshot of the registry.
    # Prints the snapshot_id to stdout.
    require_registry || return 1

    _label="${1:-manual}"
    _snap_ts="$(date -u +"%Y%m%d-%H%M%S" 2>/dev/null || python3 -c "from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S'))")"
    _snapshot_id="${_snap_ts}-${_label}"
    _snap_dir="$HARNESS_REGISTRY_DIR/snapshots/$_snapshot_id"

    mkdir -p "$_snap_dir"

    # Copy top-level JSON files
    for _f in schema-version.json current-stack.json; do
        if [ -f "$HARNESS_REGISTRY_DIR/$_f" ]; then
            cp "$HARNESS_REGISTRY_DIR/$_f" "$_snap_dir/"
        fi
    done

    # Copy subdirectories (only those that exist)
    for _d in guardrails projects profiles security auto-mode schedules cloud-tasks plan-capabilities; do
        if [ -d "$HARNESS_REGISTRY_DIR/$_d" ]; then
            cp -R "$HARNESS_REGISTRY_DIR/$_d" "$_snap_dir/"
        fi
    done

    echo "$_snapshot_id"
}
