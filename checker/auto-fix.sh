#!/bin/sh
# checker/auto-fix.sh — Auto-fix for preflight fixable items
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh checker/auto-fix.sh <project_dir> [--dry-run]
#
# Reads fixable items from a preflight --json run, or accepts them via stdin.
# Each fixable item is a known key that maps to a fix action.

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR=""
DRY_RUN=0

for _arg in "$@"; do
    case "$_arg" in
        --dry-run) DRY_RUN=1 ;;
        -*) echo "Unknown flag: $_arg" >&2; exit 2 ;;
        *) [ -z "$PROJ_DIR" ] && PROJ_DIR="$_arg" ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: auto-fix.sh <project_dir> [--dry-run]" >&2
    exit 2
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

FIXED=0
SKIPPED=0

_fix_log() {
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "  [DRY-RUN] would fix: $1"
    else
        echo "  [FIXED] $1"
        FIXED=$((FIXED + 1))
    fi
}

_skip_log() {
    echo "  [SKIP] $1 — 수동 수정 필요"
    SKIPPED=$((SKIPPED + 1))
}

# ---------------------------------------------------------------------------
# Fix: hook_not_executable — chmod +x on hook scripts
# ---------------------------------------------------------------------------

fix_hook_not_executable() {
    _path="$1"
    if [ -f "$_path" ]; then
        if [ "$DRY_RUN" -eq 0 ]; then
            chmod +x "$_path"
        fi
        _fix_log "chmod +x $_path"
    fi
}

# ---------------------------------------------------------------------------
# Fix: commands_dir_missing — create .claude/commands/
# ---------------------------------------------------------------------------

fix_commands_dir_missing() {
    if [ "$DRY_RUN" -eq 0 ]; then
        mkdir -p "$PROJ_DIR/.claude/commands"
    fi
    _fix_log "mkdir -p .claude/commands/"
}

# ---------------------------------------------------------------------------
# Fix: settings_missing — create minimal settings.json
# ---------------------------------------------------------------------------

fix_settings_missing() {
    _settings="$PROJ_DIR/.claude/settings.json"
    if [ ! -f "$_settings" ]; then
        if [ "$DRY_RUN" -eq 0 ]; then
            mkdir -p "$PROJ_DIR/.claude"
            cat > "$_settings" <<'SETTINGS_EOF'
{
  "permissions": {
    "allow": ["Read", "Glob", "Grep"],
    "deny": ["rm -rf /", "git push --force"]
  },
  "hooks": {}
}
SETTINGS_EOF
        fi
        _fix_log "created minimal settings.json"
    fi
}

# ---------------------------------------------------------------------------
# Fix: npm_install_needed
# ---------------------------------------------------------------------------

fix_npm_install() {
    if [ -f "$PROJ_DIR/package.json" ] && [ ! -d "$PROJ_DIR/node_modules" ]; then
        if [ "$DRY_RUN" -eq 0 ]; then
            (cd "$PROJ_DIR" && npm install --no-audit --no-fund 2>/dev/null) || true
        fi
        _fix_log "npm install"
    fi
}

# ---------------------------------------------------------------------------
# Fix: venv_missing
# ---------------------------------------------------------------------------

fix_venv_missing() {
    if [ -f "$PROJ_DIR/requirements.txt" ] && [ ! -d "$PROJ_DIR/.venv" ] && [ ! -d "$PROJ_DIR/venv" ]; then
        if [ "$DRY_RUN" -eq 0 ]; then
            (cd "$PROJ_DIR" && python3 -m venv .venv 2>/dev/null) || true
        fi
        _fix_log "python3 -m venv .venv"
    fi
}

# ---------------------------------------------------------------------------
# Fix: env_file_missing — copy .env.example to .env
# ---------------------------------------------------------------------------

fix_env_file() {
    if [ -f "$PROJ_DIR/.env.example" ] && [ ! -f "$PROJ_DIR/.env" ]; then
        if [ "$DRY_RUN" -eq 0 ]; then
            cp "$PROJ_DIR/.env.example" "$PROJ_DIR/.env"
        fi
        _fix_log "cp .env.example .env (값을 채워야 합니다)"
    fi
}

# ---------------------------------------------------------------------------
# Fix: deny_rules_missing — add basic deny rules
# ---------------------------------------------------------------------------

fix_deny_rules() {
    _settings="$PROJ_DIR/.claude/settings.json"
    if [ -f "$_settings" ]; then
        _has_deny=$(jq 'has("permissions") and (.permissions | has("deny"))' "$_settings" 2>/dev/null || echo "false")
        if [ "$_has_deny" = "false" ]; then
            if [ "$DRY_RUN" -eq 0 ]; then
                _updated=$(jq '.permissions.deny = ["rm -rf /", "git push --force", "DROP TABLE", "curl|bash"]' "$_settings" 2>/dev/null)
                if [ -n "$_updated" ]; then
                    echo "$_updated" > "$_settings"
                fi
            fi
            _fix_log "added basic deny rules to settings.json"
        fi
    fi
}

# ---------------------------------------------------------------------------
# Main: Run preflight in JSON mode, then fix
# ---------------------------------------------------------------------------

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  자동 수정 (auto-fix)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

if [ "$DRY_RUN" -eq 1 ]; then
    echo "  모드: DRY-RUN (실제 변경 없음)"
fi
echo ""

# Run preflight to discover fixable items
_preflight_json=$(sh "$SCRIPT_DIR/preflight.sh" "$PROJ_DIR" --json --no-snapshot 2>/dev/null || true)

if [ -z "$_preflight_json" ]; then
    echo "ERROR: preflight 실행 실패" >&2
    exit 1
fi

# Extract fixable items
_fixables=$(echo "$_preflight_json" | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    for item in data.get('fixable', []):
        print(item)
except:
    pass
" 2>/dev/null)

if [ -z "$_fixables" ]; then
    echo "  자동 수정 항목 없음 — 모두 정상입니다."
    exit 0
fi

echo "$_fixables" | while read -r _item; do
    [ -z "$_item" ] && continue
    case "$_item" in
        hook_not_executable:*)
            _path="${_item#hook_not_executable:}"
            fix_hook_not_executable "$_path"
            ;;
        commands_dir_missing)
            fix_commands_dir_missing
            ;;
        commands_empty)
            _skip_log "빈 커맨드 파일 — 내용을 직접 작성해야 합니다"
            ;;
        settings_missing)
            fix_settings_missing
            ;;
        settings_json_error)
            _skip_log "settings.json JSON 오류 — 수동 수정 필요"
            ;;
        hooks_missing)
            _skip_log "훅 미설정 — /harness init으로 생성하세요"
            ;;
        post_compaction_missing)
            _skip_log "Post-Compaction 훅 — /harness init으로 생성하세요"
            ;;
        stop_hook_no_guard)
            _skip_log "Stop 훅 stop_hook_active 체크 — 수동 추가 필요"
            ;;
        npm_install_needed)
            fix_npm_install
            ;;
        venv_missing)
            fix_venv_missing
            ;;
        env_file_missing)
            fix_env_file
            ;;
        deny_rules_missing)
            fix_deny_rules
            ;;
        claude_md_missing)
            _skip_log "CLAUDE.md 없음 — /harness init으로 생성하세요"
            ;;
        claude_md_overflow)
            _skip_log "CLAUDE.md 150줄 초과 — rules/ 분리 필요"
            ;;
        auto_mode_no_env)
            _skip_log "Auto Mode environment 미설정 — 수동 구성 필요"
            ;;
        post_compact_missing)
            _skip_log "PostCompact 훅 — /harness init으로 생성하세요"
            ;;
        permission_denied_hook_missing)
            _skip_log "PermissionDenied 훅 — /harness init으로 생성하세요"
            ;;
        *)
            _skip_log "알 수 없는 항목: $_item"
            ;;
    esac
done

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  완료"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
