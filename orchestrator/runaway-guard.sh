#!/bin/sh
# orchestrator/runaway-guard.sh — Runaway session detection and prevention
# Implements R04-runaway-guard guardrail rule.
#
# Tracks consecutive tool calls in a session and warns/blocks when thresholds
# are exceeded. Designed to be called from PreToolUse hooks.
#
# Usage:
#   sh orchestrator/runaway-guard.sh check <project_dir> [--json]
#   sh orchestrator/runaway-guard.sh record <project_dir> <tool_name>
#   sh orchestrator/runaway-guard.sh reset <project_dir>
#   sh orchestrator/runaway-guard.sh status <project_dir> [--json]
#   sh orchestrator/runaway-guard.sh configure <project_dir> --warn <N> --block <N>
#
# Exit codes:
#   0 = OK (under threshold)
#   1 = Warning (approaching threshold)
#   2 = Block (threshold exceeded, stop the session)

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

HARNESS_REGISTRY_DIR="${HARNESS_REGISTRY_DIR:-$HOME/.claude/harness-registry}"

# Default thresholds
DEFAULT_WARN_THRESHOLD=50
DEFAULT_BLOCK_THRESHOLD=100
DEFAULT_SAME_TOOL_WARN=20
DEFAULT_SAME_TOOL_BLOCK=40

usage() {
    echo "Usage: sh orchestrator/runaway-guard.sh <subcommand> <project_dir> [options]" >&2
    echo "서브커맨드: check | record | reset | status | configure" >&2
    exit 1
}

# --- Helpers ---

_state_dir() {
    _proj_hash="$(printf '%s' "$1" | cksum | awk '{print $1}')"
    echo "$HARNESS_REGISTRY_DIR/runaway-state/$_proj_hash"
}

_ensure_state() {
    _sd="$(_state_dir "$1")"
    mkdir -p "$_sd"
    # Initialize counter file if missing
    if [ ! -f "$_sd/counter.json" ]; then
        cat > "$_sd/counter.json" <<EOF
{
  "project_dir": "$1",
  "total_calls": 0,
  "consecutive_same": 0,
  "last_tool": "",
  "session_start": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
  "history": []
}
EOF
    fi
    echo "$_sd"
}

_load_config() {
    _sd="$(_state_dir "$1")"
    if [ -f "$_sd/config.json" ]; then
        cat "$_sd/config.json"
    else
        printf '{"warn_threshold":%d,"block_threshold":%d,"same_tool_warn":%d,"same_tool_block":%d}\n' \
            "$DEFAULT_WARN_THRESHOLD" "$DEFAULT_BLOCK_THRESHOLD" \
            "$DEFAULT_SAME_TOOL_WARN" "$DEFAULT_SAME_TOOL_BLOCK"
    fi
}

# --- Subcommands ---

cmd_check() {
    _proj="$1"; shift
    _as_json=false
    for _a in "$@"; do
        case "$_a" in
            --json) _as_json=true ;;
        esac
    done

    _sd="$(_ensure_state "$_proj")"
    _counter="$(cat "$_sd/counter.json")"
    _config="$(_load_config "$_proj")"

    _total="$(printf '%s\n' "$_counter" | jq -r '.total_calls')"
    _consec="$(printf '%s\n' "$_counter" | jq -r '.consecutive_same')"
    _last="$(printf '%s\n' "$_counter" | jq -r '.last_tool')"
    _warn="$(printf '%s\n' "$_config" | jq -r '.warn_threshold')"
    _block="$(printf '%s\n' "$_config" | jq -r '.block_threshold')"
    _sw="$(printf '%s\n' "$_config" | jq -r '.same_tool_warn')"
    _sb="$(printf '%s\n' "$_config" | jq -r '.same_tool_block')"

    _status="ok"
    _exit_code=0
    _reason=""

    # Check block thresholds first
    if [ "$_total" -ge "$_block" ] 2>/dev/null; then
        _status="block"
        _exit_code=2
        _reason="Total tool calls ($_total) exceeded block threshold ($_block)"
    elif [ "$_consec" -ge "$_sb" ] 2>/dev/null; then
        _status="block"
        _exit_code=2
        _reason="Same tool '$_last' called $_consec times consecutively (block threshold: $_sb)"
    elif [ "$_total" -ge "$_warn" ] 2>/dev/null; then
        _status="warn"
        _exit_code=1
        _reason="Total tool calls ($_total) approaching block threshold ($_block)"
    elif [ "$_consec" -ge "$_sw" ] 2>/dev/null; then
        _status="warn"
        _exit_code=1
        _reason="Same tool '$_last' called $_consec times consecutively (warn threshold: $_sw)"
    fi

    if $_as_json; then
        printf '{"status":"%s","total_calls":%s,"consecutive_same":%s,"last_tool":"%s","reason":"%s","thresholds":{"warn":%s,"block":%s,"same_tool_warn":%s,"same_tool_block":%s}}\n' \
            "$_status" "$_total" "$_consec" "$_last" "$_reason" \
            "$_warn" "$_block" "$_sw" "$_sb"
    else
        if [ "$_status" = "ok" ]; then
            echo "Runaway guard: OK (total=$_total, consecutive=$_consec)"
        elif [ "$_status" = "warn" ]; then
            echo "WARNING: $_reason" >&2
        else
            echo "BLOCKED: $_reason" >&2
        fi
    fi

    return $_exit_code
}

cmd_record() {
    _proj="$1"; shift
    _tool="$1"

    if [ -z "$_tool" ]; then
        echo "ERROR: tool_name required" >&2
        return 1
    fi

    _sd="$(_ensure_state "$_proj")"
    _counter="$(cat "$_sd/counter.json")"

    _total="$(printf '%s\n' "$_counter" | jq -r '.total_calls')"
    _last="$(printf '%s\n' "$_counter" | jq -r '.last_tool')"
    _consec="$(printf '%s\n' "$_counter" | jq -r '.consecutive_same')"

    _total=$((_total + 1))
    if [ "$_tool" = "$_last" ]; then
        _consec=$((_consec + 1))
    else
        _consec=1
    fi

    # Update counter (keep last 20 in history)
    printf '%s\n' "$_counter" | jq \
        --arg tool "$_tool" \
        --argjson total "$_total" \
        --argjson consec "$_consec" \
        '.total_calls = $total | .consecutive_same = $consec | .last_tool = $tool | .history = (.history + [$tool])[-20:]' \
        > "$_sd/counter.json"

    echo "$_total"
}

cmd_reset() {
    _proj="$1"
    _sd="$(_state_dir "$_proj")"
    if [ -f "$_sd/counter.json" ]; then
        rm -f "$_sd/counter.json"
        echo "Runaway guard state reset."
    else
        echo "No state to reset."
    fi
}

cmd_status() {
    _proj="$1"; shift
    _as_json=false
    for _a in "$@"; do
        case "$_a" in
            --json) _as_json=true ;;
        esac
    done

    _sd="$(_ensure_state "$_proj")"
    _counter="$(cat "$_sd/counter.json")"
    _config="$(_load_config "$_proj")"

    if $_as_json; then
        printf '%s\n' "$_counter" | jq --argjson config "$_config" '. + {config: $config}'
    else
        _total="$(printf '%s\n' "$_counter" | jq -r '.total_calls')"
        _consec="$(printf '%s\n' "$_counter" | jq -r '.consecutive_same')"
        _last="$(printf '%s\n' "$_counter" | jq -r '.last_tool')"
        _start="$(printf '%s\n' "$_counter" | jq -r '.session_start')"
        echo "Runaway Guard Status"
        echo "  Session start: $_start"
        echo "  Total calls: $_total"
        echo "  Last tool: $_last (consecutive: $_consec)"
    fi
}

cmd_configure() {
    _proj="$1"; shift
    _warn="$DEFAULT_WARN_THRESHOLD"
    _block="$DEFAULT_BLOCK_THRESHOLD"

    while [ $# -gt 0 ]; do
        case "$1" in
            --warn) _warn="$2"; shift 2 ;;
            --block) _block="$2"; shift 2 ;;
            *) shift ;;
        esac
    done

    _sd="$(_ensure_state "$_proj")"
    printf '{"warn_threshold":%s,"block_threshold":%s,"same_tool_warn":%s,"same_tool_block":%s}\n' \
        "$_warn" "$_block" "$DEFAULT_SAME_TOOL_WARN" "$DEFAULT_SAME_TOOL_BLOCK" \
        > "$_sd/config.json"
    echo "Runaway guard configured: warn=$_warn, block=$_block"
}

# --- Main dispatch ---

if [ $# -lt 2 ]; then
    usage
fi

_subcmd="$1"; shift
_project_dir="$1"; shift

case "$_subcmd" in
    check)     cmd_check "$_project_dir" "$@" ;;
    record)    cmd_record "$_project_dir" "$@" ;;
    reset)     cmd_reset "$_project_dir" "$@" ;;
    status)    cmd_status "$_project_dir" "$@" ;;
    configure) cmd_configure "$_project_dir" "$@" ;;
    *)         usage ;;
esac
