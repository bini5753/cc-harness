#!/bin/sh
# checker/snapshot.sh — Project + registry snapshot create/list/restore
# POSIX-compatible. Sources core/registry.sh for registry operations.
# Usage:
#   sh checker/snapshot.sh create <project_dir> [label]
#   sh checker/snapshot.sh list
#   sh checker/snapshot.sh restore <snapshot_id> <project_dir> [--dry-run]

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_snap_timestamp() {
    date -u +"%Y%m%d-%H%M%S" 2>/dev/null \
        || python3 -c "from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime('%Y%m%d-%H%M%S'))"
}

_snapshot_base_dir() {
    echo "$HARNESS_REGISTRY_DIR/snapshots"
}

# ---------------------------------------------------------------------------
# create: snapshot project harness files + registry state
# ---------------------------------------------------------------------------

snapshot_create() {
    _proj_dir="${1:-.}"
    _label="${2:-preflight}"

    require_registry || return 1

    _ts="$(_snap_timestamp)"
    _snapshot_id="${_ts}-${_label}"
    _snap_dir="$(_snapshot_base_dir)/$_snapshot_id"

    mkdir -p "$_snap_dir/registry"
    mkdir -p "$_snap_dir/project"

    # --- 1. Registry state ---
    for _f in schema-version.json current-stack.json; do
        [ -f "$HARNESS_REGISTRY_DIR/$_f" ] && cp "$HARNESS_REGISTRY_DIR/$_f" "$_snap_dir/registry/"
    done
    for _d in guardrails projects profiles security auto-mode schedules cloud-tasks plan-capabilities; do
        [ -d "$HARNESS_REGISTRY_DIR/$_d" ] && cp -R "$HARNESS_REGISTRY_DIR/$_d" "$_snap_dir/registry/"
    done

    # --- 2. Project harness files ---
    _proj_dir="$(cd "$_proj_dir" && pwd)"

    # CLAUDE.md
    [ -f "$_proj_dir/CLAUDE.md" ] && cp "$_proj_dir/CLAUDE.md" "$_snap_dir/project/"

    # .claude/ directory (settings, hooks, commands, agents, rules)
    if [ -d "$_proj_dir/.claude" ]; then
        mkdir -p "$_snap_dir/project/.claude"
        for _sub in settings.json settings.local.json hooks commands agents rules; do
            if [ -e "$_proj_dir/.claude/$_sub" ]; then
                cp -R "$_proj_dir/.claude/$_sub" "$_snap_dir/project/.claude/"
            fi
        done
    fi

    # --- 3. Metadata ---
    cat > "$_snap_dir/metadata.json" <<META_EOF
{
  "snapshot_id": "$_snapshot_id",
  "label": "$_label",
  "created_at": "$(_utc_timestamp)",
  "project_dir": "$_proj_dir",
  "harness_version": "$HARNESS_VERSION"
}
META_EOF

    echo "$_snapshot_id"
}

# ---------------------------------------------------------------------------
# list: show all snapshots with metadata
# ---------------------------------------------------------------------------

snapshot_list() {
    require_registry || return 1

    _base="$(_snapshot_base_dir)"
    if [ ! -d "$_base" ]; then
        echo "No snapshots found."
        return 0
    fi

    _count=0
    for _snap_dir in "$_base"/*/; do
        [ -d "$_snap_dir" ] || continue
        _id="$(basename "$_snap_dir")"
        # Skip non-snapshot dirs (like those without metadata.json)
        _meta="$_snap_dir/metadata.json"
        if [ -f "$_meta" ]; then
            _label="$(jq -r '.label // "unknown"' "$_meta" 2>/dev/null)"
            _created="$(jq -r '.created_at // "unknown"' "$_meta" 2>/dev/null)"
            _proj="$(jq -r '.project_dir // "unknown"' "$_meta" 2>/dev/null)"
            printf "  %s  [%s]  %s  %s\n" "$_id" "$_label" "$_created" "$_proj"
        else
            # Legacy snapshot (from registry_snapshot) — no metadata
            printf "  %s  [legacy]\n" "$_id"
        fi
        _count=$((_count + 1))
    done

    if [ "$_count" -eq 0 ]; then
        echo "No snapshots found."
    else
        echo ""
        echo "Total: $_count snapshot(s)"
    fi
}

# ---------------------------------------------------------------------------
# restore: restore project + registry from snapshot
# ---------------------------------------------------------------------------

snapshot_restore() {
    _snapshot_id="$1"
    _proj_dir="${2:-.}"
    _dry_run="${3:-}"

    require_registry || return 1

    if [ -z "$_snapshot_id" ]; then
        echo "ERROR: snapshot_id required" >&2
        return 1
    fi

    _snap_dir="$(_snapshot_base_dir)/$_snapshot_id"
    if [ ! -d "$_snap_dir" ]; then
        echo "ERROR: Snapshot not found: $_snapshot_id" >&2
        return 1
    fi

    _proj_dir="$(cd "$_proj_dir" && pwd)"

    if [ "$_dry_run" = "--dry-run" ]; then
        echo "DRY-RUN: Would restore from snapshot $_snapshot_id"
        echo ""
        echo "Registry files to restore:"
        if [ -d "$_snap_dir/registry" ]; then
            (cd "$_snap_dir/registry" && find . -type f | sed 's|^./|  |')
        else
            echo "  (none)"
        fi
        echo ""
        echo "Project files to restore to $_proj_dir:"
        if [ -d "$_snap_dir/project" ]; then
            (cd "$_snap_dir/project" && find . -type f | sed 's|^./|  |')
        else
            echo "  (none)"
        fi
        return 0
    fi

    # --- Pre-restore safety snapshot ---
    _pre_id="$(snapshot_create "$_proj_dir" "pre-restore")"
    echo "Safety snapshot created: $_pre_id"

    # --- Restore registry ---
    if [ -d "$_snap_dir/registry" ]; then
        for _f in "$_snap_dir/registry"/*.json; do
            [ -f "$_f" ] && cp "$_f" "$HARNESS_REGISTRY_DIR/"
        done
        for _d in "$_snap_dir/registry"/*/; do
            [ -d "$_d" ] || continue
            _dirname="$(basename "$_d")"
            # Skip snapshots dir to avoid recursive copy
            [ "$_dirname" = "snapshots" ] && continue
            rm -rf "$HARNESS_REGISTRY_DIR/$_dirname"
            cp -R "$_d" "$HARNESS_REGISTRY_DIR/$_dirname"
        done
    fi

    # --- Restore project files ---
    if [ -d "$_snap_dir/project" ]; then
        # CLAUDE.md
        [ -f "$_snap_dir/project/CLAUDE.md" ] && cp "$_snap_dir/project/CLAUDE.md" "$_proj_dir/"

        # .claude/ directory
        if [ -d "$_snap_dir/project/.claude" ]; then
            mkdir -p "$_proj_dir/.claude"
            for _sub in settings.json settings.local.json hooks commands agents rules; do
                if [ -e "$_snap_dir/project/.claude/$_sub" ]; then
                    rm -rf "$_proj_dir/.claude/$_sub"
                    cp -R "$_snap_dir/project/.claude/$_sub" "$_proj_dir/.claude/"
                fi
            done
        fi
    fi

    echo "Restored from snapshot: $_snapshot_id"
}

# ---------------------------------------------------------------------------
# Main dispatch
# ---------------------------------------------------------------------------

case "${1:-}" in
    create)
        snapshot_create "${2:-}" "${3:-}"
        ;;
    list)
        snapshot_list
        ;;
    restore)
        snapshot_restore "$2" "${3:-}" "${4:-}"
        ;;
    *)
        echo "Usage: snapshot.sh {create|list|restore} [args...]" >&2
        echo "" >&2
        echo "  create <project_dir> [label]           Create a snapshot" >&2
        echo "  list                                    List all snapshots" >&2
        echo "  restore <id> <project_dir> [--dry-run]  Restore from snapshot" >&2
        exit 1
        ;;
esac
