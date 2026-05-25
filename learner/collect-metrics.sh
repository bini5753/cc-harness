#!/bin/sh
# learner/collect-metrics.sh — Session metrics collector
# POSIX-compatible. Sources core/registry.sh.
# Designed to be called from Stop hook or manually via /harness learn.
#
# Collects: context usage, cost, Auto Mode stats, scheduling stats,
#           background agent stats, cloud tasks stats, auto-fix stats.
#
# Usage: sh learner/collect-metrics.sh <project_id> [--json] [--session-file <path>]
#
# Input sources:
#   --session-file: path to session data JSON (from Stop hook stdin or file)
#   stdin: if no --session-file, reads JSON from stdin
#   If neither available, collects minimal metrics from registry state.
#
# Output: appends metric entry to registry metrics/<project_id>/<date>.jsonl
#
# Exit codes:
#   0 = success
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJECT_ID=""
JSON_OUTPUT=0
SESSION_FILE=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            session-file) SESSION_FILE="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)         JSON_OUTPUT=1 ;;
        --session-file) _next_flag="session-file" ;;
        -*)
            echo "Unknown flag: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$PROJECT_ID" ]; then
                PROJECT_ID="$_arg"
            else
                echo "Unexpected argument: $_arg" >&2
                exit 2
            fi
            ;;
    esac
done

if [ -z "$PROJECT_ID" ]; then
    echo "Usage: collect-metrics.sh <project_id> [--json] [--session-file <path>]" >&2
    exit 2
fi

require_registry || exit 1

# ---------------------------------------------------------------------------
# Read session data
# ---------------------------------------------------------------------------

SESSION_DATA=""

if [ -n "$SESSION_FILE" ] && [ -f "$SESSION_FILE" ]; then
    SESSION_DATA="$(cat "$SESSION_FILE")"
elif [ ! -t 0 ]; then
    # Read from stdin (piped from Stop hook)
    SESSION_DATA="$(cat)"
fi

# Validate JSON if we have session data
if [ -n "$SESSION_DATA" ]; then
    if ! echo "$SESSION_DATA" | jq empty 2>/dev/null; then
        echo "WARNING: Invalid JSON in session data, using empty metrics" >&2
        SESSION_DATA=""
    fi
fi

# ---------------------------------------------------------------------------
# Extract metrics from session data
# ---------------------------------------------------------------------------

_ts="$(_utc_timestamp)"
_date="$(echo "$_ts" | cut -c1-10)"

# Helper: extract field with default
_extract() {
    # $1 = jq path, $2 = default value
    if [ -n "$SESSION_DATA" ]; then
        _val="$(echo "$SESSION_DATA" | jq -r "$1 // empty" 2>/dev/null)"
        if [ -n "$_val" ] && [ "$_val" != "null" ]; then
            echo "$_val"
            return
        fi
    fi
    echo "$2"
}

# Helper: extract numeric field with default
_extract_num() {
    # $1 = jq path, $2 = default value
    if [ -n "$SESSION_DATA" ]; then
        _val="$(echo "$SESSION_DATA" | jq -r "$1 // empty" 2>/dev/null)"
        if [ -n "$_val" ] && [ "$_val" != "null" ]; then
            echo "$_val"
            return
        fi
    fi
    echo "$2"
}

# --- Core metrics ---
CONTEXT_USED=$(_extract_num ".context.tokens_used" "0")
CONTEXT_LIMIT=$(_extract_num ".context.tokens_limit" "0")
CONTEXT_PCT=$(_extract_num ".context.usage_pct" "0")
COMPACTIONS=$(_extract_num ".context.compactions" "0")

# --- Cost metrics ---
COST_INPUT_TOKENS=$(_extract_num ".cost.input_tokens" "0")
COST_OUTPUT_TOKENS=$(_extract_num ".cost.output_tokens" "0")
COST_CACHE_READ=$(_extract_num ".cost.cache_read_tokens" "0")
COST_CACHE_WRITE=$(_extract_num ".cost.cache_write_tokens" "0")
COST_TOTAL_USD=$(_extract_num ".cost.total_usd" "0")
COST_MODEL=$(_extract ".cost.model" "unknown")

# --- Auto Mode metrics ---
AUTO_MODE_ENABLED=$(_extract ".auto_mode.enabled" "false")
AUTO_MODE_APPROVED=$(_extract_num ".auto_mode.permissions_auto_approved" "0")
AUTO_MODE_BLOCKED=$(_extract_num ".auto_mode.permissions_blocked" "0")
AUTO_MODE_FALLBACK=$(_extract_num ".auto_mode.permissions_fallback_to_manual" "0")
AUTO_MODE_OVERHEAD=$(_extract_num ".auto_mode.classifier_overhead_tokens" "0")

# Extract blocked patterns as JSON array
AUTO_MODE_BLOCKED_PATTERNS="[]"
if [ -n "$SESSION_DATA" ]; then
    _bp="$(echo "$SESSION_DATA" | jq -c '.auto_mode.blocked_patterns // []' 2>/dev/null)"
    if [ -n "$_bp" ] && [ "$_bp" != "null" ]; then
        AUTO_MODE_BLOCKED_PATTERNS="$_bp"
    fi
fi

# --- Scheduling metrics ---
LOOP_EXECUTIONS=$(_extract_num ".scheduling.loop_executions" "0")
LOOP_TOTAL_TOKENS=$(_extract_num ".scheduling.loop_total_tokens" "0")
SCHEDULED_TASKS_COMPLETED=$(_extract_num ".scheduling.scheduled_tasks_completed" "0")

# --- Background agent metrics ---
BG_SPAWNED=$(_extract_num ".background_agents.spawned" "0")
BG_COMPLETED=$(_extract_num ".background_agents.completed" "0")
BG_PARTIAL=$(_extract_num ".background_agents.partial_results" "0")

# --- Cloud Tasks metrics ---
CLOUD_ACTIVE=$(_extract_num ".cloud_tasks.active" "0")
CLOUD_COMPLETED=$(_extract_num ".cloud_tasks.completed_runs" "0")
CLOUD_FAILED=$(_extract_num ".cloud_tasks.failed_runs" "0")
CLOUD_TOKENS=$(_extract_num ".cloud_tasks.total_tokens" "0")

# --- Auto-Fix metrics ---
AUTOFIX_PRS=$(_extract_num ".auto_fix.prs_watched" "0")
AUTOFIX_CI_FIXES=$(_extract_num ".auto_fix.ci_fixes_applied" "0")
AUTOFIX_REVIEW=$(_extract_num ".auto_fix.review_comments_addressed" "0")
AUTOFIX_MERGES=$(_extract_num ".auto_fix.auto_merges" "0")

# --- Plan capabilities ---
PLAN_TYPE=$(_extract ".plan_capabilities.plan_type" "unknown")

# --- Session metadata ---
SESSION_DURATION=$(_extract_num ".session.duration_seconds" "0")
SESSION_TOOL_CALLS=$(_extract_num ".session.tool_calls" "0")

# ---------------------------------------------------------------------------
# Build metric JSON
# ---------------------------------------------------------------------------

METRIC_JSON="$(jq -n -c \
    --arg ts "$_ts" \
    --arg pid "$PROJECT_ID" \
    --argjson ctx_used "$CONTEXT_USED" \
    --argjson ctx_limit "$CONTEXT_LIMIT" \
    --argjson ctx_pct "$CONTEXT_PCT" \
    --argjson compactions "$COMPACTIONS" \
    --argjson cost_in "$COST_INPUT_TOKENS" \
    --argjson cost_out "$COST_OUTPUT_TOKENS" \
    --argjson cost_cache_r "$COST_CACHE_READ" \
    --argjson cost_cache_w "$COST_CACHE_WRITE" \
    --argjson cost_usd "$COST_TOTAL_USD" \
    --arg cost_model "$COST_MODEL" \
    --arg am_enabled "$AUTO_MODE_ENABLED" \
    --argjson am_approved "$AUTO_MODE_APPROVED" \
    --argjson am_blocked "$AUTO_MODE_BLOCKED" \
    --argjson am_fallback "$AUTO_MODE_FALLBACK" \
    --argjson am_overhead "$AUTO_MODE_OVERHEAD" \
    --argjson am_patterns "$AUTO_MODE_BLOCKED_PATTERNS" \
    --argjson loop_exec "$LOOP_EXECUTIONS" \
    --argjson loop_tokens "$LOOP_TOTAL_TOKENS" \
    --argjson sched_done "$SCHEDULED_TASKS_COMPLETED" \
    --argjson bg_spawn "$BG_SPAWNED" \
    --argjson bg_done "$BG_COMPLETED" \
    --argjson bg_partial "$BG_PARTIAL" \
    --argjson cloud_active "$CLOUD_ACTIVE" \
    --argjson cloud_done "$CLOUD_COMPLETED" \
    --argjson cloud_fail "$CLOUD_FAILED" \
    --argjson cloud_tok "$CLOUD_TOKENS" \
    --argjson af_prs "$AUTOFIX_PRS" \
    --argjson af_ci "$AUTOFIX_CI_FIXES" \
    --argjson af_rev "$AUTOFIX_REVIEW" \
    --argjson af_merge "$AUTOFIX_MERGES" \
    --arg plan "$PLAN_TYPE" \
    --argjson duration "$SESSION_DURATION" \
    --argjson tools "$SESSION_TOOL_CALLS" \
    '{
        timestamp: $ts,
        project_id: $pid,
        context: {
            tokens_used: $ctx_used,
            tokens_limit: $ctx_limit,
            usage_pct: $ctx_pct,
            compactions: $compactions
        },
        cost: {
            input_tokens: $cost_in,
            output_tokens: $cost_out,
            cache_read_tokens: $cost_cache_r,
            cache_write_tokens: $cost_cache_w,
            total_usd: $cost_usd,
            model: $cost_model
        },
        auto_mode: {
            enabled: ($am_enabled == "true"),
            permissions_auto_approved: $am_approved,
            permissions_blocked: $am_blocked,
            permissions_fallback_to_manual: $am_fallback,
            classifier_overhead_tokens: $am_overhead,
            blocked_patterns: $am_patterns
        },
        scheduling: {
            loop_executions: $loop_exec,
            loop_total_tokens: $loop_tokens,
            scheduled_tasks_completed: $sched_done
        },
        background_agents: {
            spawned: $bg_spawn,
            completed: $bg_done,
            partial_results: $bg_partial
        },
        cloud_tasks: {
            active: $cloud_active,
            completed_runs: $cloud_done,
            failed_runs: $cloud_fail,
            total_tokens: $cloud_tok
        },
        auto_fix: {
            prs_watched: $af_prs,
            ci_fixes_applied: $af_ci,
            review_comments_addressed: $af_rev,
            auto_merges: $af_merge
        },
        plan_capabilities: {
            plan_type: $plan
        },
        session: {
            duration_seconds: $duration,
            tool_calls: $tools
        }
    }'
)"

# ---------------------------------------------------------------------------
# Persist metric
# ---------------------------------------------------------------------------

registry_append_metric "${PROJECT_ID}/${_date}.jsonl" "$METRIC_JSON"

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" = "1" ]; then
    echo "$METRIC_JSON"
else
    echo "Metric collected for project '$PROJECT_ID' at $_ts"
    echo "  Context: ${CONTEXT_PCT}% used (${CONTEXT_USED}/${CONTEXT_LIMIT} tokens, ${COMPACTIONS} compactions)"
    echo "  Cost: \$${COST_TOTAL_USD} (model: ${COST_MODEL})"
    if [ "$AUTO_MODE_ENABLED" = "true" ]; then
        echo "  Auto Mode: approved=${AUTO_MODE_APPROVED} blocked=${AUTO_MODE_BLOCKED} fallback=${AUTO_MODE_FALLBACK}"
    fi
    if [ "$LOOP_EXECUTIONS" != "0" ]; then
        echo "  Scheduling: ${LOOP_EXECUTIONS} loop executions (${LOOP_TOTAL_TOKENS} tokens)"
    fi
    if [ "$BG_SPAWNED" != "0" ]; then
        echo "  Background: ${BG_SPAWNED} spawned, ${BG_COMPLETED} completed"
    fi
    if [ "$CLOUD_ACTIVE" != "0" ] || [ "$CLOUD_DONE" != "0" ]; then
        echo "  Cloud Tasks: ${CLOUD_ACTIVE} active, ${CLOUD_COMPLETED} completed, ${CLOUD_FAILED} failed"
    fi
fi

exit 0
