#!/bin/sh
# context/budget-analyzer.sh — Context budget analyzer
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh context/budget-analyzer.sh <project_dir> [--json] [--context-window <size>] [--project-id <id>]
#
# Measures actual token counts for each persistent context component, calls
# core/context-budget.py for budget calculations, and optionally saves results
# to the registry metrics store.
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

PROJ_DIR=""
JSON_OUTPUT=0
CONTEXT_WINDOW=200000
PROJECT_ID=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            context-window) CONTEXT_WINDOW="$_arg" ;;
            project-id)     PROJECT_ID="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)             JSON_OUTPUT=1 ;;
        --context-window)   _next_flag="context-window" ;;
        --project-id)       _next_flag="project-id" ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            else
                echo "예상치 못한 인수: $_arg" >&2
                exit 2
            fi
            ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "사용법: budget-analyzer.sh <project_dir> [--json] [--context-window <size>] [--project-id <id>]" >&2
    exit 2
fi

if [ ! -d "$PROJ_DIR" ]; then
    echo "오류: 프로젝트 디렉토리를 찾을 수 없음: $PROJ_DIR" >&2
    exit 1
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# Default project ID from dirname
if [ -z "$PROJECT_ID" ]; then
    PROJECT_ID="$(basename "$PROJ_DIR")"
fi

check_python3 || exit 1

# ---------------------------------------------------------------------------
# Token estimation helpers
# ---------------------------------------------------------------------------

# Estimate tokens from a file: bytes / 4
_file_tokens() {
    # $1 = file path
    # Returns 0 if file does not exist
    if [ ! -f "$1" ]; then
        echo "0"
        return
    fi
    _bytes=$(wc -c < "$1" 2>/dev/null || echo "0")
    # Strip leading whitespace from wc output (BSD/macOS wc adds spaces)
    _bytes=$(printf '%s' "$_bytes" | tr -d ' ')
    echo $((_bytes / 4))
}

# Estimate tokens for all files in a directory matching a glob
_dir_tokens() {
    # $1 = directory path, $2 = glob pattern (e.g. "*.md")
    _total=0
    if [ ! -d "$1" ]; then
        echo "0"
        return
    fi
    for _f in "$1"/$2; do
        [ -f "$_f" ] || continue
        _t=$(_file_tokens "$_f")
        _total=$((_total + _t))
    done
    echo "$_total"
}

# Sum tokens across multiple files listed one per line via stdin
_sum_tokens_from_paths() {
    _total=0
    while IFS= read -r _fpath; do
        [ -z "$_fpath" ] && continue
        [ -f "$_fpath" ] || continue
        _t=$(_file_tokens "$_fpath")
        _total=$((_total + _t))
    done
    echo "$_total"
}

# ---------------------------------------------------------------------------
# 1. CLAUDE.md
# ---------------------------------------------------------------------------

CLAUDE_MD_FILE="$PROJ_DIR/CLAUDE.md"
CLAUDE_MD_TOKENS=$(_file_tokens "$CLAUDE_MD_FILE")

# ---------------------------------------------------------------------------
# 2. .claude/rules/*.md
# ---------------------------------------------------------------------------

RULES_DIR="$PROJ_DIR/.claude/rules"
RULES_TOKENS=$(_dir_tokens "$RULES_DIR" "*.md")

# ---------------------------------------------------------------------------
# 3. MCP schemas — from .claude/settings.json mcpServers
# ---------------------------------------------------------------------------

SETTINGS_FILE="$PROJ_DIR/.claude/settings.json"
MCP_TOKENS=0

if [ -f "$SETTINGS_FILE" ] && command -v jq >/dev/null 2>&1; then
    # Extract MCP server names to find associated schema files
    # Each MCP server contributes tool schemas to the context.
    # We estimate from the settings block size (name + command + args + env)
    # as an approximation since actual schemas aren't stored locally.
    _mcp_count=$(jq -r '(.mcpServers // {}) | keys | length' "$SETTINGS_FILE" 2>/dev/null || echo "0")
    if [ "$_mcp_count" -gt 0 ]; then
        # Extract the raw mcpServers JSON block size as byte estimate
        _mcp_bytes=$(jq -c '.mcpServers // {}' "$SETTINGS_FILE" 2>/dev/null | wc -c | tr -d ' ')
        # Each MCP server's tool schema is typically ~5-20x the size of its config entry.
        # Use a conservative 10x multiplier for the schema overhead.
        MCP_TOKENS=$((_mcp_bytes * 10 / 4))
    fi
fi

# ---------------------------------------------------------------------------
# 4. Skill descriptions — from .claude/settings.json customCommands
# ---------------------------------------------------------------------------

SKILL_DESC_TOKENS=0
HARNESS_SKILL_DESC_TOKENS=0

if [ -f "$SETTINGS_FILE" ] && command -v jq >/dev/null 2>&1; then
    # Extract description fields from all customCommands
    _skill_desc_bytes=$(jq -r '
        (.customCommands // [])[]
        | .description // ""
    ' "$SETTINGS_FILE" 2>/dev/null | wc -c | tr -d ' ')
    SKILL_DESC_TOKENS=$((_skill_desc_bytes / 4))

    # cc-harness own skill descriptions: commands with "harness" in name
    _harness_skill_bytes=$(jq -r '
        (.customCommands // [])[]
        | select(.name | test("harness"; "i"))
        | .description // ""
    ' "$SETTINGS_FILE" 2>/dev/null | wc -c | tr -d ' ')
    HARNESS_SKILL_DESC_TOKENS=$((_harness_skill_bytes / 4))
fi

# ---------------------------------------------------------------------------
# 5. Command descriptions — from .claude/settings.json customCommands
# ---------------------------------------------------------------------------

COMMAND_DESC_TOKENS=0
HARNESS_COMMAND_DESC_TOKENS=0

if [ -f "$SETTINGS_FILE" ] && command -v jq >/dev/null 2>&1; then
    # Command content is the full markdown body of each custom command
    # Approximate from the entire customCommands array size
    _cmd_bytes=$(jq -c '.customCommands // []' "$SETTINGS_FILE" 2>/dev/null | wc -c | tr -d ' ')
    COMMAND_DESC_TOKENS=$((_cmd_bytes / 4))

    # cc-harness own commands
    _harness_cmd_bytes=$(jq -c '
        [(.customCommands // [])[]
        | select(.name | test("harness"; "i"))]
    ' "$SETTINGS_FILE" 2>/dev/null | wc -c | tr -d ' ')
    HARNESS_COMMAND_DESC_TOKENS=$((_harness_cmd_bytes / 4))
fi

# Subtract skill desc from command desc to avoid double-counting
# (skill desc was already counted above; command desc is incremental)
if [ "$COMMAND_DESC_TOKENS" -ge "$SKILL_DESC_TOKENS" ]; then
    COMMAND_DESC_TOKENS=$((COMMAND_DESC_TOKENS - SKILL_DESC_TOKENS))
fi
if [ "$HARNESS_COMMAND_DESC_TOKENS" -ge "$HARNESS_SKILL_DESC_TOKENS" ]; then
    HARNESS_COMMAND_DESC_TOKENS=$((HARNESS_COMMAND_DESC_TOKENS - HARNESS_SKILL_DESC_TOKENS))
fi

# ---------------------------------------------------------------------------
# 6. Auto-memory files — ~/.claude/projects/*/memory/*.md
# ---------------------------------------------------------------------------

AUTO_MEMORY_TOKENS=0

# Find the project-specific memory directory by matching project path encoding
# Claude encodes project path as directory name with / replaced by -
_encoded_proj=$(printf '%s' "$PROJ_DIR" | sed 's|/|-|g')
_memory_dir="$HOME/.claude/projects/${_encoded_proj}/memory"

if [ -d "$_memory_dir" ]; then
    AUTO_MEMORY_TOKENS=$(_dir_tokens "$_memory_dir" "*.md")
fi

# Also check generic ~/.claude/projects/*/memory/ for any project
if [ "$AUTO_MEMORY_TOKENS" -eq 0 ]; then
    for _mdir in "$HOME/.claude/projects"/*/memory; do
        [ -d "$_mdir" ] || continue
        _t=$(_dir_tokens "$_mdir" "*.md")
        AUTO_MEMORY_TOKENS=$((AUTO_MEMORY_TOKENS + _t))
    done
fi

# ---------------------------------------------------------------------------
# 7. SessionStart hook stdout estimation
# ---------------------------------------------------------------------------
# SessionStart hooks run scripts whose output appears in the context.
# Estimate from the preflight.sh / budget-analyzer.sh typical output size.
# Conservative estimate: ~500 tokens for a typical hook output.

SESSION_START_TOKENS=500

if [ -f "$SETTINGS_FILE" ] && command -v jq >/dev/null 2>&1; then
    _hook_count=$(jq -r '
        (.hooks // {})
        | (.SessionStart // [])
        | length
    ' "$SETTINGS_FILE" 2>/dev/null || echo "0")
    # Each hook: ~500 token base + script size estimate
    if [ "$_hook_count" -gt 0 ]; then
        SESSION_START_TOKENS=$((_hook_count * 500))
        # Also add size of hook script files
        _hook_scripts=$(jq -r '
            (.hooks // {})
            | (.SessionStart // [])[]
            | .command // ""
            | split(" ")[0]
        ' "$SETTINGS_FILE" 2>/dev/null || true)
        if [ -n "$_hook_scripts" ]; then
            _hook_extra=$(printf '%s\n' "$_hook_scripts" | _sum_tokens_from_paths)
            SESSION_START_TOKENS=$((SESSION_START_TOKENS + _hook_extra))
        fi
    fi
fi

# ---------------------------------------------------------------------------
# cc-harness self overhead
# ---------------------------------------------------------------------------

HARNESS_SELF_TOKENS=$((HARNESS_COMMAND_DESC_TOKENS + HARNESS_SKILL_DESC_TOKENS))

# ---------------------------------------------------------------------------
# Call core/context-budget.py
# ---------------------------------------------------------------------------

BUDGET_JSON=$(python3 "$PROJECT_ROOT/core/context-budget.py" \
    --context-window "$CONTEXT_WINDOW" \
    --claude-md-tokens "$CLAUDE_MD_TOKENS" \
    --rules-tokens "$RULES_TOKENS" \
    --mcp-tokens "$MCP_TOKENS" \
    --skill-desc-tokens "$SKILL_DESC_TOKENS" \
    --auto-memory-tokens "$AUTO_MEMORY_TOKENS" \
    --command-desc-tokens "$COMMAND_DESC_TOKENS" \
    2>&1) || {
    echo "오류: context-budget.py 실행 실패" >&2
    echo "$BUDGET_JSON" >&2
    exit 1
}

# Validate JSON output
if ! printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    echo "오류: context-budget.py가 유효하지 않은 JSON을 반환함" >&2
    echo "$BUDGET_JSON" >&2
    exit 1
fi

# Extract values for output
_status=$(printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','unknown'))" 2>/dev/null || echo "unknown")
_total_persistent_tokens=$(printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('total_persistent_tokens',0))" 2>/dev/null || echo "0")
_total_persistent_pct=$(printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('total_persistent_pct',0))" 2>/dev/null || echo "0")
_available_pct=$(printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('available_for_work_pct',0))" 2>/dev/null || echo "0")
_harness_self_pct=$(printf '%s' "$BUDGET_JSON" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('harness_self_pct',0))" 2>/dev/null || echo "0")
_warnings=$(printf '%s' "$BUDGET_JSON" | python3 -c "
import sys,json
d=json.load(sys.stdin)
ws=d.get('warnings',[])
print(len(ws))
for w in ws:
    print(w)
" 2>/dev/null || echo "0")
_warn_count=$(printf '%s' "$_warnings" | head -1)

# Recalculate totals to include SESSION_START_TOKENS (not passed to context-budget.py)
_total_persistent_tokens=$((_total_persistent_tokens + SESSION_START_TOKENS))
_total_persistent_pct=$(python3 -c "print('{:.2f}'.format($_total_persistent_tokens / $CONTEXT_WINDOW * 100))" 2>/dev/null || echo "$_total_persistent_pct")
_available_pct=$(python3 -c "print('{:.2f}'.format(max(0, 100 - $_total_persistent_tokens / $CONTEXT_WINDOW * 100)))" 2>/dev/null || echo "$_available_pct")

# ---------------------------------------------------------------------------
# Save to registry metrics
# ---------------------------------------------------------------------------

_ts="$(_utc_timestamp)"

if registry_exists 2>/dev/null; then
    _metric_dir="metrics/${PROJECT_ID}"
    _reg_dir="$(registry_dir)/${_metric_dir}"
    mkdir -p "$_reg_dir"

    # Build full result JSON including session_start and harness overhead
    _full_json=$(printf '%s' "$BUDGET_JSON" | python3 -c "
import sys,json
d = json.load(sys.stdin)
d['timestamp'] = '${_ts}'
d['project_id'] = '${PROJECT_ID}'
d['project_dir'] = '${PROJ_DIR}'
d['session_start_tokens'] = ${SESSION_START_TOKENS}
d['harness_self_tokens'] = ${HARNESS_SELF_TOKENS}
d['components']['session_start'] = {
    'tokens': ${SESSION_START_TOKENS},
    'pct': round(${SESSION_START_TOKENS} / d['context_window'] * 100, 2)
}
print(json.dumps(d, indent=2))
" 2>/dev/null || printf '%s' "$BUDGET_JSON")

    _reg_file="$_reg_dir/context-efficiency.json"
    registry_write_locked "$_reg_file" "$_full_json"
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

_fmt_tokens() {
    # $1 = token count — format with comma thousands separator
    python3 -c "print('{:,}'.format($1))" 2>/dev/null || echo "$1"
}

_pct_of() {
    # $1 = tokens, $2 = context window
    python3 -c "print('{:.2f}'.format($1 / $2 * 100))" 2>/dev/null || echo "?"
}

if [ "$JSON_OUTPUT" = "1" ]; then
    # Emit full JSON with additional fields
    printf '%s' "$BUDGET_JSON" | python3 -c "
import sys,json
d = json.load(sys.stdin)
d['timestamp'] = '${_ts}'
d['project_id'] = '${PROJECT_ID}'
d['project_dir'] = '${PROJ_DIR}'
d['session_start_tokens'] = ${SESSION_START_TOKENS}
d['harness_self_tokens'] = ${HARNESS_SELF_TOKENS}
d['harness_self_command_desc_tokens'] = ${HARNESS_COMMAND_DESC_TOKENS}
d['harness_self_skill_desc_tokens'] = ${HARNESS_SKILL_DESC_TOKENS}
d['components']['session_start'] = {
    'tokens': ${SESSION_START_TOKENS},
    'pct': round(${SESSION_START_TOKENS} / d['context_window'] * 100, 2)
}
print(json.dumps(d, indent=2))
"
else
    # Human-readable Korean output
    _cw_k=$((CONTEXT_WINDOW / 1000))

    echo ""
    echo "📊 컨텍스트 예산 분석: $PROJECT_ID"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        "CLAUDE.md" \
        "~$(_fmt_tokens "$CLAUDE_MD_TOKENS")" \
        "$(_pct_of "$CLAUDE_MD_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        ".claude/rules/" \
        "~$(_fmt_tokens "$RULES_TOKENS")" \
        "$(_pct_of "$RULES_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        "MCP 스키마" \
        "~$(_fmt_tokens "$MCP_TOKENS")" \
        "$(_pct_of "$MCP_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        "스킬 설명" \
        "~$(_fmt_tokens "$SKILL_DESC_TOKENS")" \
        "$(_pct_of "$SKILL_DESC_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        "커맨드 설명" \
        "~$(_fmt_tokens "$COMMAND_DESC_TOKENS")" \
        "$(_pct_of "$COMMAND_DESC_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s %s 토큰 (%s%% of %dK)\n' \
        "자동 메모리" \
        "~$(_fmt_tokens "$AUTO_MEMORY_TOKENS")" \
        "$(_pct_of "$AUTO_MEMORY_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    printf '  %-22s ~%s 토큰 (%s%% of %dK)\n' \
        "SessionStart 훅 출력" \
        "$(_fmt_tokens "$SESSION_START_TOKENS")" \
        "$(_pct_of "$SESSION_START_TOKENS" "$CONTEXT_WINDOW")" \
        "$_cw_k"
    echo "───────────────────────────────────────────────────"
    printf '  %-22s %s 토큰 (%s%%)\n' \
        "합계 (영구 컨텍스트)" \
        "~$(_fmt_tokens "$_total_persistent_tokens")" \
        "$_total_persistent_pct"
    printf '  %-22s %s%%\n' \
        "작업 가용 컨텍스트" \
        "$_available_pct"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # cc-harness self overhead section
    echo ""
    echo "  [cc-harness 자체 오버헤드]"
    printf '    %-20s %s 토큰\n' \
        "커맨드 설명" \
        "~$(_fmt_tokens "$HARNESS_COMMAND_DESC_TOKENS")"
    printf '    %-20s %s 토큰\n' \
        "스킬 설명" \
        "~$(_fmt_tokens "$HARNESS_SKILL_DESC_TOKENS")"
    printf '    %-20s %s 토큰 (%s%%)\n' \
        "합계" \
        "~$(_fmt_tokens "$HARNESS_SELF_TOKENS")" \
        "$_harness_self_pct"

    # Status and warnings
    echo ""
    if [ "$_status" = "within_budget" ]; then
        echo "  상태: 예산 범위 내 ✓"
    else
        echo "  상태: 예산 초과 경고 !"
    fi

    if [ "$_warn_count" -gt 0 ]; then
        echo ""
        echo "  경고:"
        printf '%s' "$_warnings" | tail -n +2 | while IFS= read -r _w; do
            [ -z "$_w" ] && continue
            printf '    - %s\n' "$_w"
        done
    fi

    echo ""

    if registry_exists 2>/dev/null; then
        echo "  결과 저장: $(registry_dir)/metrics/${PROJECT_ID}/context-efficiency.json"
    fi
fi

exit 0
