#!/bin/sh
# scout/scan.sh — Source scanner: checks configured sources for updates/opportunities
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh scout/scan.sh <project_dir> [--json] [--source <id>] [--quick]
#
# Exit codes:
#   0 = scan completed (findings may be 0)
#   1 = error
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SOURCES_FILE="$SCRIPT_DIR/sources.json"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR=""
JSON_OUTPUT=0
SOURCE_FILTER=""
QUICK_MODE=0

for _arg in "$@"; do
    case "$_arg" in
        --json) JSON_OUTPUT=1 ;;
        --quick) QUICK_MODE=1 ;;
        --source) _next_is_source=1 ;;
        -*)
            if [ "${_next_is_source:-}" = "1" ]; then
                SOURCE_FILTER="$_arg"
                _next_is_source=""
            else
                echo "Unknown flag: $_arg" >&2; exit 2
            fi
            ;;
        *)
            if [ "${_next_is_source:-}" = "1" ]; then
                SOURCE_FILTER="$_arg"
                _next_is_source=""
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            fi
            ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: scan.sh <project_dir> [--json] [--source <id>] [--quick]" >&2
    exit 2
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Detect project language from current-stack or profiler
# ---------------------------------------------------------------------------

detect_language() {
    # Try current-stack.json in registry first
    if registry_exists 2>/dev/null; then
        _stack_file="$HARNESS_REGISTRY_DIR/current-stack.json"
        if [ -f "$_stack_file" ]; then
            _lang=$(jq -r '.language // empty' "$_stack_file" 2>/dev/null)
            if [ -n "$_lang" ]; then
                echo "$_lang"
                return
            fi
        fi
    fi

    # Fallback: simple file-based detection
    if [ -f "$PROJ_DIR/package.json" ]; then
        if [ -f "$PROJ_DIR/tsconfig.json" ]; then
            echo "typescript"
        else
            echo "javascript"
        fi
    elif [ -f "$PROJ_DIR/requirements.txt" ] || [ -f "$PROJ_DIR/pyproject.toml" ] || [ -f "$PROJ_DIR/setup.py" ]; then
        echo "python"
    elif [ -f "$PROJ_DIR/Cargo.toml" ]; then
        echo "rust"
    elif [ -f "$PROJ_DIR/go.mod" ]; then
        echo "go"
    else
        echo "unknown"
    fi
}

PROJECT_LANG=$(detect_language)

# ---------------------------------------------------------------------------
# Result tracking
# ---------------------------------------------------------------------------

FINDINGS=""
FINDING_COUNT=0
SCANNED_SOURCES=0
ERRORS=""

_add_finding() {
    # $1=source_id $2=type $3=severity(info|low|medium|high) $4=title $5=detail
    FINDING_COUNT=$((FINDING_COUNT + 1))
    FINDINGS="${FINDINGS}{\"id\":${FINDING_COUNT},\"source\":\"${1}\",\"type\":\"${2}\",\"severity\":\"${3}\",\"title\":\"${4}\",\"detail\":\"${5}\"}
"
}

_add_error() {
    ERRORS="${ERRORS}${1}
"
}

# ---------------------------------------------------------------------------
# Cache management
# ---------------------------------------------------------------------------

_cache_dir() {
    if registry_exists 2>/dev/null; then
        echo "$HARNESS_REGISTRY_DIR/scout-history/cache"
    else
        echo "/tmp/cc-harness-scout-cache"
    fi
}

_cache_file() {
    echo "$(_cache_dir)/${1}.json"
}

_cache_is_valid() {
    _cf="$(_cache_file "$1")"
    [ ! -f "$_cf" ] && return 1

    _ttl_hours=$(jq -r '.scan_config.cache_ttl_hours // 24' "$SOURCES_FILE" 2>/dev/null || echo "24")
    _ttl_seconds=$((_ttl_hours * 3600))

    # Get file modification time
    _mtime=$(python3 -c "import os,time; print(int(time.time() - os.path.getmtime('$_cf')))" 2>/dev/null || echo "999999")
    [ "$_mtime" -lt "$_ttl_seconds" ]
}

_cache_write() {
    # $1=source_id $2=json_content
    _cd="$(_cache_dir)"
    mkdir -p "$_cd"
    printf '%s\n' "$2" > "$(_cache_file "$1")"
}

_cache_read() {
    cat "$(_cache_file "$1")" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Source-specific scanners
# ---------------------------------------------------------------------------

scan_npm_outdated() {
    [ "$PROJECT_LANG" != "javascript" ] && [ "$PROJECT_LANG" != "typescript" ] && return
    [ ! -f "$PROJ_DIR/package.json" ] && return

    if _cache_is_valid "npm_registry" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    # Check outdated packages
    _outdated=$(cd "$PROJ_DIR" && npm outdated --json 2>/dev/null || echo "{}")
    _outdated_count=$(echo "$_outdated" | python3 -c "
import sys,json
try:
    d = json.load(sys.stdin)
    print(len(d))
except:
    print(0)
" 2>/dev/null || echo "0")

    if [ "$_outdated_count" -gt 0 ]; then
        _add_finding "npm_registry" "outdated_deps" "low" \
            "npm 패키지 ${_outdated_count}개 업데이트 가능" \
            "npm outdated로 확인. npm update 또는 개별 업그레이드 권장"
    fi

    # Check security audit
    _audit_out=$(cd "$PROJ_DIR" && npm audit --json 2>/dev/null || echo "{}")
    _vuln_count=$(echo "$_audit_out" | python3 -c "
import sys,json
try:
    d = json.load(sys.stdin)
    v = d.get('metadata',{}).get('vulnerabilities',{})
    print(sum(v.get(k,0) for k in ['high','critical']))
except:
    print(0)
" 2>/dev/null || echo "0")

    if [ "$_vuln_count" -gt 0 ]; then
        _add_finding "npm_registry" "security_audit" "high" \
            "npm 보안 취약점 ${_vuln_count}개 (high/critical)" \
            "npm audit fix 또는 수동 업그레이드 필요"
    fi

    _cache_write "npm_registry" "{\"outdated\":$_outdated_count,\"vulns\":$_vuln_count,\"ts\":\"$(_utc_timestamp)\"}"
}

scan_pip_outdated() {
    [ "$PROJECT_LANG" != "python" ] && return
    [ ! -f "$PROJ_DIR/requirements.txt" ] && [ ! -f "$PROJ_DIR/pyproject.toml" ] && return

    if _cache_is_valid "pip_registry" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    # Check outdated packages (only if venv is active or pip is available)
    _pip_cmd="pip3"
    [ -f "$PROJ_DIR/.venv/bin/pip" ] && _pip_cmd="$PROJ_DIR/.venv/bin/pip"
    [ -f "$PROJ_DIR/venv/bin/pip" ] && _pip_cmd="$PROJ_DIR/venv/bin/pip"

    _outdated=$($_pip_cmd list --outdated --format=json 2>/dev/null || echo "[]")
    _outdated_count=$(echo "$_outdated" | python3 -c "
import sys,json
try:
    print(len(json.load(sys.stdin)))
except:
    print(0)
" 2>/dev/null || echo "0")

    if [ "$_outdated_count" -gt 0 ]; then
        _add_finding "pip_registry" "outdated_deps" "low" \
            "pip 패키지 ${_outdated_count}개 업데이트 가능" \
            "pip list --outdated로 확인. pip install --upgrade 권장"
    fi

    # Check pip-audit if available
    if command -v pip-audit >/dev/null 2>&1; then
        _audit=$(pip-audit --format=json -r "$PROJ_DIR/requirements.txt" 2>/dev/null || echo "[]")
        _vuln_count=$(echo "$_audit" | python3 -c "
import sys,json
try:
    print(len(json.load(sys.stdin)))
except:
    print(0)
" 2>/dev/null || echo "0")

        if [ "$_vuln_count" -gt 0 ]; then
            _add_finding "pip_registry" "security_audit" "high" \
                "pip 보안 취약점 ${_vuln_count}개" \
                "pip-audit로 확인. 취약 패키지 업그레이드 필요"
        fi
    fi

    _cache_write "pip_registry" "{\"outdated\":$_outdated_count,\"ts\":\"$(_utc_timestamp)\"}"
}

scan_cargo_outdated() {
    [ "$PROJECT_LANG" != "rust" ] && return
    [ ! -f "$PROJ_DIR/Cargo.toml" ] && return

    if _cache_is_valid "cargo_registry" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    if command -v cargo >/dev/null 2>&1; then
        # cargo outdated requires the cargo-outdated plugin
        if cargo outdated --help >/dev/null 2>&1; then
            _outdated_count=$(cd "$PROJ_DIR" && cargo outdated 2>/dev/null | grep -c "^[a-zA-Z]" || echo "0")
            if [ "$_outdated_count" -gt 0 ]; then
                _add_finding "cargo_registry" "outdated_deps" "low" \
                    "Cargo 크레이트 ${_outdated_count}개 업데이트 가능" \
                    "cargo update 또는 개별 업그레이드 권장"
            fi
        fi

        # cargo audit
        if cargo audit --help >/dev/null 2>&1; then
            _vuln_count=$(cd "$PROJ_DIR" && cargo audit 2>/dev/null | grep -c "^warning" || echo "0")
            if [ "$_vuln_count" -gt 0 ]; then
                _add_finding "cargo_registry" "security_audit" "high" \
                    "Cargo 보안 취약점 ${_vuln_count}개" \
                    "cargo audit로 확인. 취약 크레이트 업그레이드 필요"
            fi
        fi
    fi

    _cache_write "cargo_registry" "{\"ts\":\"$(_utc_timestamp)\"}"
}

scan_go_outdated() {
    [ "$PROJECT_LANG" != "go" ] && return
    [ ! -f "$PROJ_DIR/go.mod" ] && return

    if _cache_is_valid "go_modules" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    if command -v go >/dev/null 2>&1; then
        _outdated=$(cd "$PROJ_DIR" && go list -u -m -json all 2>/dev/null | python3 -c "
import sys,json
count = 0
buf = ''
for line in sys.stdin:
    buf += line
    if line.strip() == '}':
        try:
            obj = json.loads(buf)
            if 'Update' in obj:
                count += 1
        except:
            pass
        buf = ''
print(count)
" 2>/dev/null || echo "0")

        if [ "$_outdated" -gt 0 ]; then
            _add_finding "go_modules" "outdated_deps" "low" \
                "Go 모듈 ${_outdated}개 업데이트 가능" \
                "go get -u 또는 개별 업그레이드 권장"
        fi
    fi

    _cache_write "go_modules" "{\"ts\":\"$(_utc_timestamp)\"}"
}

scan_mcp_servers() {
    if _cache_is_valid "mcp_servers" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    # Check if project uses MCP, suggest relevant servers
    _settings="$PROJ_DIR/.claude/settings.json"
    _current_mcps=""
    if [ -f "$_settings" ]; then
        _current_mcps=$(jq -r '.mcpServers // {} | keys[]' "$_settings" 2>/dev/null || echo "")
    fi

    # Suggest MCP servers based on project characteristics
    _suggestions=""

    # Database projects
    if [ -n "$(find "$PROJ_DIR" -maxdepth 3 -name '*.sql' -o -name 'schema.prisma' -o -name 'migrations' -type d 2>/dev/null | head -1)" ]; then
        case "$_current_mcps" in
            *postgres*|*sqlite*) ;;
            *) _suggestions="${_suggestions}database MCP server; " ;;
        esac
    fi

    # Git usage (always suggest if not present)
    if [ -d "$PROJ_DIR/.git" ]; then
        case "$_current_mcps" in
            *git*) ;;
            *) _suggestions="${_suggestions}git MCP server; " ;;
        esac
    fi

    # Memory for long sessions
    case "$_current_mcps" in
        *memory*) ;;
        *) _suggestions="${_suggestions}memory MCP server (긴 세션용); " ;;
    esac

    if [ -n "$_suggestions" ]; then
        _add_finding "mcp_servers" "tool_suggestion" "info" \
            "MCP 서버 추천" \
            "$_suggestions"
    fi

    _cache_write "mcp_servers" "{\"checked\":true,\"ts\":\"$(_utc_timestamp)\"}"
}

scan_cli_tools() {
    if _cache_is_valid "cli_tools" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    _missing_tools=""

    case "$PROJECT_LANG" in
        javascript|typescript)
            # Check for linter/formatter
            if [ ! -f "$PROJ_DIR/.eslintrc"* ] && [ ! -f "$PROJ_DIR/eslint.config"* ] && \
               ! jq -e '.eslintConfig' "$PROJ_DIR/package.json" >/dev/null 2>&1; then
                _missing_tools="${_missing_tools}ESLint (린터 미설정); "
            fi
            if [ ! -f "$PROJ_DIR/.prettierrc"* ] && [ ! -f "$PROJ_DIR/prettier.config"* ]; then
                _missing_tools="${_missing_tools}Prettier (포매터 미설정); "
            fi
            ;;
        python)
            if ! command -v ruff >/dev/null 2>&1; then
                _missing_tools="${_missing_tools}ruff (린터/포매터 미설치); "
            fi
            if ! command -v mypy >/dev/null 2>&1; then
                _missing_tools="${_missing_tools}mypy (타입 체커 미설치); "
            fi
            ;;
        rust)
            # Clippy is usually included with rustup
            ;;
        go)
            if ! command -v golangci-lint >/dev/null 2>&1; then
                _missing_tools="${_missing_tools}golangci-lint (린터 미설치); "
            fi
            ;;
    esac

    if [ -n "$_missing_tools" ]; then
        _add_finding "cli_tools" "tool_suggestion" "low" \
            "CLI 도구 추천 ($PROJECT_LANG)" \
            "$_missing_tools"
    fi

    _cache_write "cli_tools" "{\"lang\":\"$PROJECT_LANG\",\"ts\":\"$(_utc_timestamp)\"}"
}

scan_claude_powerup() {
    # [v5] Check if user might benefit from /powerup lessons
    if _cache_is_valid "claude_powerup" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    _topics=""

    # Suggest hooks lesson if no hooks configured
    _settings="$PROJ_DIR/.claude/settings.json"
    if [ ! -f "$_settings" ] || [ "$(jq -r '.hooks // {} | length' "$_settings" 2>/dev/null)" = "0" ]; then
        _topics="${_topics}hooks (훅 미설정); "
    fi

    # Suggest agents lesson if no agents
    if [ ! -d "$PROJ_DIR/.claude/agents" ] || [ -z "$(ls -A "$PROJ_DIR/.claude/agents" 2>/dev/null)" ]; then
        _topics="${_topics}agents (에이전트 미설정); "
    fi

    # Suggest MCP lesson if no MCP configured
    if [ -f "$_settings" ] && [ "$(jq -r '.mcpServers // {} | length' "$_settings" 2>/dev/null)" = "0" ]; then
        _topics="${_topics}mcp (MCP 미설정); "
    fi

    if [ -n "$_topics" ]; then
        _add_finding "claude_powerup" "learning_opportunity" "info" \
            "/powerup 레슨 추천" \
            "$_topics"
    fi

    _cache_write "claude_powerup" "{\"ts\":\"$(_utc_timestamp)\"}"
}

scan_code_review() {
    # [v5] Check if Code Review feature would benefit the project
    if _cache_is_valid "code_review" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    # Only relevant if project has a git remote (GitHub)
    if [ ! -d "$PROJ_DIR/.git" ]; then
        _cache_write "code_review" "{\"applicable\":false,\"ts\":\"$(_utc_timestamp)\"}"
        return
    fi

    _remote=$(cd "$PROJ_DIR" && git remote get-url origin 2>/dev/null || echo "")
    case "$_remote" in
        *github.com*)
            # Check plan capability if available
            _plan_available=1
            if registry_exists 2>/dev/null; then
                _cap="$HARNESS_REGISTRY_DIR/plan-capabilities/capability-map.json"
                if [ -f "$_cap" ]; then
                    _plan=$(jq -r '.detected_plan // "unknown"' "$_cap" 2>/dev/null)
                    case "$_plan" in
                        team|enterprise) _plan_available=1 ;;
                        *) _plan_available=0 ;;
                    esac
                fi
            fi

            if [ "$_plan_available" -eq 1 ]; then
                # Check if code review is already set up
                _has_review=$(cd "$PROJ_DIR" && ls .github/workflows/*.yml .github/workflows/*.yaml 2>/dev/null | xargs grep -l "claude-code-action\|code-review" 2>/dev/null | head -1)
                if [ -z "$_has_review" ]; then
                    _add_finding "code_review" "platform_feature" "info" \
                        "Code Review 기능 활용 가능" \
                        "GitHub 리포지토리에 Claude Code Review 설정 권장 (Team/Enterprise 플랜)"
                fi
            fi
            ;;
    esac

    _cache_write "code_review" "{\"applicable\":true,\"ts\":\"$(_utc_timestamp)\"}"
}

scan_github_actions() {
    if _cache_is_valid "github_actions" && [ "$QUICK_MODE" -eq 0 ]; then
        return
    fi

    SCANNED_SOURCES=$((SCANNED_SOURCES + 1))

    if [ ! -d "$PROJ_DIR/.git" ]; then
        return
    fi

    _remote=$(cd "$PROJ_DIR" && git remote get-url origin 2>/dev/null || echo "")
    case "$_remote" in
        *github.com*)
            if [ ! -d "$PROJ_DIR/.github/workflows" ]; then
                _add_finding "github_actions" "ci_suggestion" "info" \
                    "GitHub Actions 미설정" \
                    "claude-code-action으로 CI/CD 자동화 설정 가능"
            fi
            ;;
    esac

    _cache_write "github_actions" "{\"ts\":\"$(_utc_timestamp)\"}"
}

# ---------------------------------------------------------------------------
# Source filtering + execution
# ---------------------------------------------------------------------------

_should_scan() {
    # $1 = source_id
    if [ -n "$SOURCE_FILTER" ] && [ "$SOURCE_FILTER" != "$1" ]; then
        return 1
    fi

    # Check if source is enabled
    _enabled=$(jq -r ".sources[] | select(.id == \"$1\") | .enabled // true" "$SOURCES_FILE" 2>/dev/null || echo "true")
    [ "$_enabled" = "true" ]
}

_source_matches_lang() {
    # $1 = source_id
    _langs=$(jq -r ".sources[] | select(.id == \"$1\") | .languages[]" "$SOURCES_FILE" 2>/dev/null || echo "*")
    for _l in $_langs; do
        [ "$_l" = "*" ] && return 0
        [ "$_l" = "$PROJECT_LANG" ] && return 0
    done
    return 1
}

# ---------------------------------------------------------------------------
# Run all applicable scanners
# ---------------------------------------------------------------------------

run_scans() {
    _should_scan "npm_registry" && _source_matches_lang "npm_registry" && scan_npm_outdated
    _should_scan "pip_registry" && _source_matches_lang "pip_registry" && scan_pip_outdated
    _should_scan "cargo_registry" && _source_matches_lang "cargo_registry" && scan_cargo_outdated
    _should_scan "go_modules" && _source_matches_lang "go_modules" && scan_go_outdated
    _should_scan "mcp_servers" && scan_mcp_servers
    _should_scan "cli_tools" && scan_cli_tools
    _should_scan "claude_powerup" && scan_claude_powerup
    _should_scan "code_review" && scan_code_review
    _should_scan "github_actions" && scan_github_actions
}

run_scans

# ---------------------------------------------------------------------------
# Save scan history
# ---------------------------------------------------------------------------

if registry_exists 2>/dev/null; then
    _hist_dir="$HARNESS_REGISTRY_DIR/scout-history"
    mkdir -p "$_hist_dir"
    _ts="$(_utc_timestamp)"
    _hist_entry="{\"timestamp\":\"$_ts\",\"project\":\"$PROJ_DIR\",\"language\":\"$PROJECT_LANG\",\"sources_scanned\":$SCANNED_SOURCES,\"findings\":$FINDING_COUNT}"
    printf '%s\n' "$_hist_entry" >> "$_hist_dir/scan-log.jsonl"
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" -eq 1 ]; then
    printf '{\n  "project_dir": "%s",\n  "language": "%s",\n  "sources_scanned": %d,\n  "finding_count": %d,\n  "findings": [\n' \
        "$PROJ_DIR" "$PROJECT_LANG" "$SCANNED_SOURCES" "$FINDING_COUNT"
    _first=1
    echo "$FINDINGS" | while read -r _line; do
        [ -z "$_line" ] && continue
        [ "$_first" -eq 0 ] && printf ',\n'
        _first=0
        printf '    %s' "$_line"
    done
    printf '\n  ]\n}\n'
else
    echo ""
    printf '  Scout 스캔 결과\n'
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '  프로젝트: %s\n' "$PROJ_DIR"
    printf '  언어: %s\n' "$PROJECT_LANG"
    printf '  스캔 소스: %d개\n' "$SCANNED_SOURCES"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    if [ "$FINDING_COUNT" -eq 0 ]; then
        echo "  현재 스택에 새 업데이트 없음"
    else
        echo ""
        echo "$FINDINGS" | while read -r _line; do
            [ -z "$_line" ] && continue
            _title=$(echo "$_line" | python3 -c "import sys,json; print(json.loads(sys.stdin.read()).get('title',''))" 2>/dev/null || echo "?")
            _sev=$(echo "$_line" | python3 -c "import sys,json; print(json.loads(sys.stdin.read()).get('severity',''))" 2>/dev/null || echo "?")
            _detail=$(echo "$_line" | python3 -c "import sys,json; print(json.loads(sys.stdin.read()).get('detail',''))" 2>/dev/null || echo "")
            case "$_sev" in
                high)   _icon="HIGH" ;;
                medium) _icon="MED " ;;
                low)    _icon="LOW " ;;
                info)   _icon="INFO" ;;
                *)      _icon="    " ;;
            esac
            printf '  [%s] %s\n' "$_icon" "$_title"
            [ -n "$_detail" ] && printf '         %s\n' "$_detail"
        done
    fi

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '  발견: %d건\n' "$FINDING_COUNT"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
fi

exit 0
