#!/bin/sh
# propagator/propagate.sh — Main propagation orchestrator
# POSIX-compatible. Sources core/registry.sh.
# Reads approved updates from update-queue, applies them to target projects.
#
# Usage: sh propagator/propagate.sh [--json] [--dry-run] [--target <dir>] [--update <id>]
#
# Exit codes:
#   0 = success (or no updates)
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
UPDATE_ID=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            target) TARGET_DIR="$_arg" ;;
            update) UPDATE_ID="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)    JSON_OUTPUT=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --target)  _next_flag="target" ;;
        --update)  _next_flag="update" ;;
        -*)
            echo "Unknown flag: $_arg" >&2
            exit 2
            ;;
        *)
            echo "Unknown argument: $_arg" >&2
            exit 2
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Registry
# ---------------------------------------------------------------------------

require_registry || exit 1

# ---------------------------------------------------------------------------
# Collect updates from queue
# ---------------------------------------------------------------------------

QUEUE_DIR="$HARNESS_REGISTRY_DIR/update-queue"
mkdir -p "$QUEUE_DIR"

UPDATE_FILES=""
UPDATE_COUNT=0

if [ -n "$UPDATE_ID" ]; then
    # Single update mode
    _ufile="$QUEUE_DIR/${UPDATE_ID}.json"
    if [ -f "$_ufile" ]; then
        UPDATE_FILES="$_ufile"
        UPDATE_COUNT=1
    fi
else
    # All updates in queue
    for _f in "$QUEUE_DIR"/*.json; do
        [ -f "$_f" ] || continue
        UPDATE_FILES="${UPDATE_FILES}${_f}
"
        UPDATE_COUNT=$((UPDATE_COUNT + 1))
    done
fi

# ---------------------------------------------------------------------------
# No updates → early exit
# ---------------------------------------------------------------------------

if [ "$UPDATE_COUNT" -eq 0 ]; then
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"total_updates":0,"results":[],"dry_run":%s}\n' \
            "$([ "$DRY_RUN" -eq 1 ] && echo "true" || echo "false")"
    else
        echo "No updates in queue."
    fi
    exit 0
fi

# ---------------------------------------------------------------------------
# Deep merge helper (python3)
# ---------------------------------------------------------------------------

_deep_merge_json() {
    # $1 = base JSON file path
    # $2 = overlay JSON file path
    # Outputs merged JSON to stdout
    python3 -c "
import json, sys

def deep_merge(base, overlay):
    if isinstance(base, dict) and isinstance(overlay, dict):
        result = dict(base)
        for k, v in overlay.items():
            if k in result:
                result[k] = deep_merge(result[k], v)
            else:
                result[k] = v
        return result
    elif isinstance(base, list) and isinstance(overlay, list):
        # Array dedup: combine and deduplicate
        seen = []
        for item in base + overlay:
            if item not in seen:
                seen.append(item)
        return seen
    else:
        return overlay

with open(sys.argv[1]) as f1:
    base = json.load(f1)
with open(sys.argv[2]) as f2:
    overlay = json.load(f2)

merged = deep_merge(base, overlay)
print(json.dumps(merged, indent=2, ensure_ascii=False))
" "$1" "$2"
}

# ---------------------------------------------------------------------------
# Process updates
# ---------------------------------------------------------------------------

_total_applied=0
_total_skipped=0

echo "$UPDATE_FILES" | while read -r _ufile; do
    [ -z "$_ufile" ] && continue
    [ ! -f "$_ufile" ] && continue

    _uid="$(jq -r '.id // empty' "$_ufile" 2>/dev/null)"
    [ -z "$_uid" ] && continue

    _utitle="$(jq -r '.title // "untitled"' "$_ufile" 2>/dev/null)"

    # Resolve targets
    _targets=""
    if [ -n "$TARGET_DIR" ]; then
        _targets="$TARGET_DIR"
    else
        _targets="$(jq -r '.targets[]? // empty' "$_ufile" 2>/dev/null)"
    fi

    # If no targets at all, skip
    if [ -z "$_targets" ]; then
        # No target specified and no targets in update — treat as applied with no changes
        _targets="__none__"
    fi

    echo "$_targets" | while read -r _target; do
        [ -z "$_target" ] && continue

        _status="applied"
        _reason=""
        _snap_id=""
        _auto_mode_propagated="false"
        _schedule_propagated="false"

        # 6a. Check target dir exists
        if [ "$_target" = "__none__" ]; then
            # No target — just process metadata (auto_mode, schedule)
            _target=""
        elif [ ! -d "$_target" ]; then
            _status="skipped"
            _reason="directory not found"
        fi

        if [ "$_status" = "applied" ] && [ "$DRY_RUN" -eq 0 ]; then

            # 6b. Create backup (only if target dir exists)
            if [ -n "$_target" ] && [ -d "$_target" ]; then
                _snap_id="$(sh "$SCRIPT_DIR/backup.sh" "$_target" "$_uid" 2>/dev/null || echo "")"
            fi

            # 6c. Apply file changes from .payload.files
            if [ -n "$_target" ] && [ -d "$_target" ]; then
                _file_keys="$(jq -r '.payload.files // {} | keys[]' "$_ufile" 2>/dev/null)"
                echo "$_file_keys" | while read -r _fkey; do
                    [ -z "$_fkey" ] && continue

                    _merge_strategy="$(jq -r ".payload.files[\"$_fkey\"].merge_strategy // \"default\"" "$_ufile" 2>/dev/null)"
                    _target_file="$_target/$_fkey"
                    _target_dir="$(dirname "$_target_file")"
                    mkdir -p "$_target_dir"

                    case "$_merge_strategy" in
                        deep_merge)
                            # Write overlay content to temp file
                            _overlay_tmp="/tmp/propagate-overlay-$$.json"
                            jq -r ".payload.files[\"$_fkey\"].content" "$_ufile" > "$_overlay_tmp" 2>/dev/null

                            if [ -f "$_target_file" ]; then
                                _merged="$(_deep_merge_json "$_target_file" "$_overlay_tmp" 2>/dev/null)"
                                if [ -n "$_merged" ]; then
                                    printf '%s\n' "$_merged" > "$_target_file"
                                fi
                            else
                                # No existing file — just write the content
                                cp "$_overlay_tmp" "$_target_file"
                            fi
                            rm -f "$_overlay_tmp"
                            ;;
                        overwrite)
                            jq -r ".payload.files[\"$_fkey\"].content" "$_ufile" > "$_target_file" 2>/dev/null
                            ;;
                        *)
                            # Default: write content
                            jq -r ".payload.files[\"$_fkey\"].content" "$_ufile" > "$_target_file" 2>/dev/null
                            ;;
                    esac
                done
            fi

            # 6d. Append claude_md_append
            if [ -n "$_target" ] && [ -d "$_target" ]; then
                _claude_md_append="$(jq -r '.payload.claude_md_append // empty' "$_ufile" 2>/dev/null)"
                if [ -n "$_claude_md_append" ]; then
                    printf '%s\n' "$_claude_md_append" >> "$_target/CLAUDE.md"
                fi
            fi

            # 6e. Auto-mode propagation
            _auto_mode="$(jq -r '.payload.auto_mode // empty' "$_ufile" 2>/dev/null)"
            if [ -n "$_auto_mode" ]; then
                _am_dir="$HARNESS_REGISTRY_DIR/auto-mode/type-presets"
                mkdir -p "$_am_dir"
                jq '.payload.auto_mode' "$_ufile" > "$_am_dir/${_uid}.json" 2>/dev/null
                _auto_mode_propagated="true"
            fi

            # 6f. Schedule propagation
            _schedule="$(jq -r '.payload.schedule // empty' "$_ufile" 2>/dev/null)"
            if [ -n "$_schedule" ]; then
                _sched_dir="$HARNESS_REGISTRY_DIR/schedules/type-presets"
                mkdir -p "$_sched_dir"
                jq '.payload.schedule' "$_ufile" > "$_sched_dir/${_uid}.json" 2>/dev/null
                _schedule_propagated="true"
            fi

        elif [ "$DRY_RUN" -eq 1 ] && [ "$_status" = "applied" ]; then
            _status="dry_run"
        fi

        # Write result entry to temp file
        _result_entry="{\"update_id\":\"$_uid\",\"title\":\"$_utitle\",\"target\":\"${_target:-none}\",\"status\":\"$_status\""
        [ -n "$_reason" ] && _result_entry="${_result_entry},\"reason\":\"$_reason\""
        [ -n "$_snap_id" ] && _result_entry="${_result_entry},\"snapshot_id\":\"$_snap_id\""
        [ "$_auto_mode_propagated" = "true" ] && _result_entry="${_result_entry},\"auto_mode_propagated\":true"
        [ "$_schedule_propagated" = "true" ] && _result_entry="${_result_entry},\"schedule_propagated\":true"
        _result_entry="${_result_entry}}"

        printf '%s\n' "$_result_entry" >> "/tmp/propagate-entries-$$.jsonl"
    done

    # 6g. Move processed update (only if NOT dry-run)
    if [ "$DRY_RUN" -eq 0 ]; then
        mkdir -p "$QUEUE_DIR/processed"
        mv "$_ufile" "$QUEUE_DIR/processed/" 2>/dev/null || true
    fi

done

# ---------------------------------------------------------------------------
# Collect results from temp file (avoids subshell variable loss)
# ---------------------------------------------------------------------------

_entries_file="/tmp/propagate-entries-$$.jsonl"
_result_arr="["
_comma=""

if [ -f "$_entries_file" ]; then
    while IFS= read -r _line; do
        [ -z "$_line" ] && continue
        _result_arr="${_result_arr}${_comma}${_line}"
        _comma=","
    done < "$_entries_file"
fi
_result_arr="${_result_arr}]"

# Count statuses
_total_applied=0
_total_skipped=0
if [ -f "$_entries_file" ]; then
    while IFS= read -r _line; do
        [ -z "$_line" ] && continue
        _s="$(echo "$_line" | jq -r '.status' 2>/dev/null)"
        case "$_s" in
            applied) _total_applied=$((_total_applied + 1)) ;;
            skipped) _total_skipped=$((_total_skipped + 1)) ;;
        esac
    done < "$_entries_file"
fi

# Keep entries file until after output
_CLEANUP_ENTRIES="$_entries_file"

# ---------------------------------------------------------------------------
# 7. Log propagation history
# ---------------------------------------------------------------------------

_ts_end="$(_utc_timestamp)"
_hist_entry="{\"timestamp\":\"$_ts_end\",\"total_updates\":$UPDATE_COUNT,\"applied\":$_total_applied,\"skipped\":$_total_skipped,\"dry_run\":$([ "$DRY_RUN" -eq 1 ] && echo "true" || echo "false")}"
registry_append_metric "propagate-history.jsonl" "$_hist_entry"

# ---------------------------------------------------------------------------
# 8. Output results
# ---------------------------------------------------------------------------

_dry_run_val="$([ "$DRY_RUN" -eq 1 ] && echo "true" || echo "false")"

if [ "$JSON_OUTPUT" -eq 1 ]; then
    # Use jq for clean formatting
    printf '{"total_updates":%d,"applied":%d,"skipped":%d,"dry_run":%s,"results":%s}\n' \
        "$UPDATE_COUNT" "$_total_applied" "$_total_skipped" "$_dry_run_val" "$_result_arr" \
        | jq '.' 2>/dev/null || \
    printf '{"total_updates":%d,"applied":%d,"skipped":%d,"dry_run":%s,"results":%s}\n' \
        "$UPDATE_COUNT" "$_total_applied" "$_total_skipped" "$_dry_run_val" "$_result_arr"
else
    echo ""
    echo "Propagation Results"
    echo "=========================="
    printf '  Total updates: %d\n' "$UPDATE_COUNT"
    printf '  Applied: %d\n' "$_total_applied"
    printf '  Skipped: %d\n' "$_total_skipped"
    printf '  Dry run: %s\n' "$_dry_run_val"
    echo "=========================="

    if [ -f "$_CLEANUP_ENTRIES" ]; then
        echo ""
        while IFS= read -r _line; do
            [ -z "$_line" ] && continue
            _uid="$(echo "$_line" | jq -r '.update_id' 2>/dev/null)"
            _status="$(echo "$_line" | jq -r '.status' 2>/dev/null)"
            _target="$(echo "$_line" | jq -r '.target' 2>/dev/null)"
            printf '  [%s] %s -> %s\n' "$_status" "$_uid" "$_target"
        done < "$_CLEANUP_ENTRIES"
    fi
fi

rm -f "$_CLEANUP_ENTRIES"

exit 0
