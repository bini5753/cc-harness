#!/bin/sh
# context/session-bridge.sh — Session bridge manager
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh context/session-bridge.sh <subcommand> <project_dir> [options]
#
# Subcommands:
#   create-progress <project_dir>                       — Initialize PROGRESS.md
#   update-progress <project_dir>                       — Update PROGRESS.md timestamp
#   create-handoff  <project_dir> [--session-summary S] — Create SESSION-HANDOFF.md
#   load-session    <project_dir>                       — Load session state summary
#   status          <project_dir>                       — Report session bridge health
#
# Options:
#   --json                    Output JSON where applicable
#   --session-summary <text>  Optional context for create-handoff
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

SUBCOMMAND=""
PROJ_DIR=""
JSON_OUTPUT=0
SESSION_SUMMARY=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            session-summary) SESSION_SUMMARY="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)             JSON_OUTPUT=1 ;;
        --session-summary)  _next_flag="session-summary" ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            fi
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------

if [ -z "$SUBCOMMAND" ]; then
    echo "사용법: session-bridge.sh <subcommand> <project_dir> [options]" >&2
    echo "서브커맨드: create-progress | update-progress | create-handoff | load-session | status" >&2
    exit 2
fi

if [ -z "$PROJ_DIR" ]; then
    echo "오류: project_dir 인수가 필요합니다." >&2
    exit 2
fi

if [ ! -d "$PROJ_DIR" ]; then
    echo "오류: 디렉토리가 존재하지 않습니다: $PROJ_DIR" >&2
    exit 1
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"
PROGRESS_FILE="$PROJ_DIR/PROGRESS.md"
HANDOFF_FILE="$PROJ_DIR/SESSION-HANDOFF.md"

# ---------------------------------------------------------------------------
# Helper: current timestamp (local, human-readable)
# ---------------------------------------------------------------------------

_local_timestamp() {
    date "+%Y-%m-%d %H:%M"
}

# ---------------------------------------------------------------------------
# Helper: check if inside a git repo
# ---------------------------------------------------------------------------

_is_git_repo() {
    if ! command -v git >/dev/null 2>&1; then
        return 1
    fi
    git -C "$PROJ_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Helper: safe sed in-place (POSIX, macOS-compatible)
# ---------------------------------------------------------------------------

_sed_inplace() {
    # $1 = sed expression, $2 = file
    _expr="$1"
    _file="$2"
    _tmp="$_file.tmp.$$"
    sed "$_expr" "$_file" > "$_tmp" && mv "$_tmp" "$_file"
}

# ---------------------------------------------------------------------------
# Subcommand: create-progress
# ---------------------------------------------------------------------------

cmd_create_progress() {
    if [ -f "$PROGRESS_FILE" ]; then
        echo "INFO: PROGRESS.md가 이미 존재합니다: $PROGRESS_FILE"
        if [ "$JSON_OUTPUT" = "1" ]; then
            printf '{"status":"exists","file":"%s"}\n' "$PROGRESS_FILE"
        fi
        return 0
    fi

    cat > "$PROGRESS_FILE" << 'TMPL'
# PROGRESS.md (자동 생성 — cc-harness)
## 기능 목록
- ❌ (기능 목록은 ai-project-system 또는 수동으로 추가)
## 마지막 세션: (없음)
## 다음 우선순위: (없음)
TMPL

    echo "INFO: PROGRESS.md 생성 완료: $PROGRESS_FILE"
    if [ "$JSON_OUTPUT" = "1" ]; then
        printf '{"status":"created","file":"%s"}\n' "$PROGRESS_FILE"
    fi
}

# ---------------------------------------------------------------------------
# Subcommand: update-progress
# ---------------------------------------------------------------------------

cmd_update_progress() {
    # Create if not exists
    if [ ! -f "$PROGRESS_FILE" ]; then
        cmd_create_progress
    fi

    _ts="$(_local_timestamp)"

    # Update "## 마지막 세션:" line
    if grep -q "^## 마지막 세션:" "$PROGRESS_FILE"; then
        _sed_inplace "s|^## 마지막 세션:.*|## 마지막 세션: $_ts|" "$PROGRESS_FILE"
    else
        printf '\n## 마지막 세션: %s\n' "$_ts" >> "$PROGRESS_FILE"
    fi

    # Pull 다음 우선순위 from SESSION-HANDOFF.md if it exists
    if [ -f "$HANDOFF_FILE" ]; then
        # Extract first non-empty line under "## 미완료 / 다음 할 일" section
        _next_priority=""
        _in_section=0
        while IFS= read -r _line; do
            if echo "$_line" | grep -q "^## 미완료 / 다음 할 일"; then
                _in_section=1
                continue
            fi
            if [ "$_in_section" = "1" ]; then
                if echo "$_line" | grep -q "^##"; then
                    break
                fi
                # Grab first non-empty line that looks like a list item or text
                if [ -n "$_line" ] && echo "$_line" | grep -qv "^[[:space:]]*$"; then
                    _next_priority="$_line"
                    break
                fi
            fi
        done < "$HANDOFF_FILE"

        if [ -n "$_next_priority" ]; then
            # Strip leading "- " or "* " markers
            _next_priority="$(echo "$_next_priority" | sed 's/^[[:space:]]*[-*] *//')"
            if grep -q "^## 다음 우선순위:" "$PROGRESS_FILE"; then
                _sed_inplace "s|^## 다음 우선순위:.*|## 다음 우선순위: $_next_priority|" "$PROGRESS_FILE"
            else
                printf '\n## 다음 우선순위: %s\n' "$_next_priority" >> "$PROGRESS_FILE"
            fi
        fi
    fi

    echo "INFO: PROGRESS.md 업데이트 완료: $_ts"
    if [ "$JSON_OUTPUT" = "1" ]; then
        printf '{"status":"updated","file":"%s","timestamp":"%s"}\n' "$PROGRESS_FILE" "$_ts"
    fi
}

# ---------------------------------------------------------------------------
# Subcommand: create-handoff
# ---------------------------------------------------------------------------

cmd_create_handoff() {
    _ts="$(_local_timestamp)"

    # --- Section: 이번 세션 완료 (git log last 5) ---
    _completed=""
    if _is_git_repo; then
        _completed="$(git -C "$PROJ_DIR" log --oneline -5 2>/dev/null || true)"
    fi
    if [ -z "$_completed" ]; then
        _completed="(git 이력 없음)"
    fi

    # --- Section: 미완료 / 다음 할 일 (from PROGRESS.md: 🔨 or ❌ items) ---
    _todo=""
    if [ -f "$PROGRESS_FILE" ]; then
        _todo="$(grep -E "^[[:space:]]*[-*].*[🔨❌]|^[[:space:]]*[🔨❌]" "$PROGRESS_FILE" 2>/dev/null || true)"
    fi
    if [ -z "$_todo" ]; then
        _todo="(없음)"
    fi

    # --- Section: 관련 파일 (git diff --name-only staged + unstaged) ---
    _related_files=""
    if _is_git_repo; then
        _staged="$(git -C "$PROJ_DIR" diff --name-only --cached 2>/dev/null || true)"
        _unstaged="$(git -C "$PROJ_DIR" diff --name-only 2>/dev/null || true)"
        # Combine and deduplicate
        _related_files="$(printf '%s\n%s' "$_staged" "$_unstaged" | grep -v "^[[:space:]]*$" | sort -u || true)"
    fi
    if [ -z "$_related_files" ]; then
        _related_files="(변경 파일 없음)"
    fi

    # --- Optional session summary ---
    _summary_section=""
    if [ -n "$SESSION_SUMMARY" ]; then
        _summary_section="$(printf '\n## 세션 요약\n%s\n' "$SESSION_SUMMARY")"
    fi

    # --- Write handoff file ---
    {
        printf '# SESSION-HANDOFF.md (자동 생성 — cc-harness)\n'
        printf '생성 시각: %s\n' "$_ts"
        printf '\n## 이번 세션 완료\n'
        printf '%s\n' "$_completed" | sed 's/^/- /'
        printf '\n## 미완료 / 다음 할 일\n'
        printf '%s\n' "$_todo"
        printf '\n## 주의사항\n'
        printf '(사용자 노트 — 이 섹션을 수동으로 채우세요)\n'
        printf '\n## 관련 파일\n'
        printf '%s\n' "$_related_files" | sed 's/^/- /'
        if [ -n "$_summary_section" ]; then
            printf '%s\n' "$_summary_section"
        fi
    } > "$HANDOFF_FILE"

    echo "INFO: SESSION-HANDOFF.md 생성 완료: $HANDOFF_FILE"
    if [ "$JSON_OUTPUT" = "1" ]; then
        printf '{"status":"created","file":"%s","timestamp":"%s"}\n' "$HANDOFF_FILE" "$_ts"
    fi
}

# ---------------------------------------------------------------------------
# Subcommand: load-session
# ---------------------------------------------------------------------------

cmd_load_session() {
    # No session files at all
    if [ ! -f "$PROGRESS_FILE" ] && [ ! -f "$HANDOFF_FILE" ]; then
        if [ "$JSON_OUTPUT" = "1" ]; then
            printf '{"status":"no_session","message":"첫 세션입니다. /harness init으로 시작하세요."}\n'
        else
            echo "첫 세션입니다. /harness init으로 시작하세요."
        fi
        return 0
    fi

    # Parse PROGRESS.md
    _last_session="(없음)"
    _next_priority="(없음)"
    if [ -f "$PROGRESS_FILE" ]; then
        _last_session="$(grep "^## 마지막 세션:" "$PROGRESS_FILE" 2>/dev/null | sed 's/^## 마지막 세션:[[:space:]]*//' || true)"
        _next_priority="$(grep "^## 다음 우선순위:" "$PROGRESS_FILE" 2>/dev/null | sed 's/^## 다음 우선순위:[[:space:]]*//' || true)"
        [ -z "$_last_session" ] && _last_session="(없음)"
        [ -z "$_next_priority" ] && _next_priority="(없음)"
    fi

    # Count incomplete items from PROGRESS.md
    _incomplete_count=0
    if [ -f "$PROGRESS_FILE" ]; then
        _incomplete_count="$(grep -cE "[🔨❌]" "$PROGRESS_FILE" 2>/dev/null || echo 0)"
    fi

    # Related files from HANDOFF
    _related_files="(없음)"
    if [ -f "$HANDOFF_FILE" ]; then
        _files_raw=""
        _in_section=0
        while IFS= read -r _line; do
            if echo "$_line" | grep -q "^## 관련 파일"; then
                _in_section=1
                continue
            fi
            if [ "$_in_section" = "1" ]; then
                if echo "$_line" | grep -q "^##"; then
                    break
                fi
                if [ -n "$_line" ] && echo "$_line" | grep -qv "^[[:space:]]*$"; then
                    _clean="$(echo "$_line" | sed 's/^[[:space:]]*[-*] *//')"
                    if [ -n "$_files_raw" ]; then
                        _files_raw="$_files_raw, $_clean"
                    else
                        _files_raw="$_clean"
                    fi
                fi
            fi
        done < "$HANDOFF_FILE"
        [ -n "$_files_raw" ] && _related_files="$_files_raw"
    fi

    # watchPaths detection: check for changes since last session
    _watch_paths="package.json requirements.txt pyproject.toml .env tsconfig.json"
    _changed_watches=""
    if _is_git_repo; then
        for _wp in $_watch_paths; do
            _wp_full="$PROJ_DIR/$_wp"
            if [ -f "$_wp_full" ]; then
                # Check if file has uncommitted changes or recent git changes
                _has_change="$(git -C "$PROJ_DIR" diff --name-only HEAD -- "$_wp" 2>/dev/null || true)"
                _has_staged="$(git -C "$PROJ_DIR" diff --name-only --cached -- "$_wp" 2>/dev/null || true)"
                if [ -n "$_has_change" ] || [ -n "$_has_staged" ]; then
                    if [ -n "$_changed_watches" ]; then
                        _changed_watches="$_changed_watches, $_wp"
                    else
                        _changed_watches="$_wp"
                    fi
                fi
            fi
        done
    fi

    if [ "$JSON_OUTPUT" = "1" ]; then
        _changed_json="null"
        [ -n "$_changed_watches" ] && _changed_json="\"$_changed_watches\""
        printf '{"status":"ok","last_session":"%s","next_priority":"%s","incomplete_count":%s,"related_files":"%s","watch_changes":%s}\n' \
            "$_last_session" "$_next_priority" "$_incomplete_count" "$_related_files" "$_changed_json"
    else
        printf '📋 이전 세션 상태:\n'
        printf '  마지막 세션: %s\n' "$_last_session"
        printf '  다음 우선순위: %s\n' "$_next_priority"
        printf '  미완료 항목: %s개\n' "$_incomplete_count"
        printf '  관련 파일: %s\n' "$_related_files"
        if [ -n "$_changed_watches" ]; then
            printf '\n⚠️  watchPaths 변경 감지: %s\n' "$_changed_watches"
        fi
    fi
}

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------

cmd_status() {
    _ts_now="$(_utc_timestamp)"

    # PROGRESS.md status
    _prog_exists=0
    _prog_mtime=""
    if [ -f "$PROGRESS_FILE" ]; then
        _prog_exists=1
        _prog_mtime="$(date -r "$PROGRESS_FILE" "+%Y-%m-%d %H:%M" 2>/dev/null || stat -c "%y" "$PROGRESS_FILE" 2>/dev/null | cut -c1-16 || echo "알 수 없음")"
    fi

    # HANDOFF status
    _handoff_exists=0
    _handoff_mtime=""
    if [ -f "$HANDOFF_FILE" ]; then
        _handoff_exists=1
        _handoff_mtime="$(date -r "$HANDOFF_FILE" "+%Y-%m-%d %H:%M" 2>/dev/null || stat -c "%y" "$HANDOFF_FILE" 2>/dev/null | cut -c1-16 || echo "알 수 없음")"
    fi

    # auto-memory overlap check
    _memory_dir="$HOME/.claude/projects"
    _overlap_files=""
    _overlap_warning=""
    if [ -d "$_memory_dir" ]; then
        # Look for memory files that contain task-specific keywords (not just style/naming patterns)
        _task_keywords="TODO|FIXME|다음 할 일|미완료|우선순위|SESSION"
        _found="$(find "$_memory_dir" -name "*.md" -o -name "*.txt" 2>/dev/null | \
            while IFS= read -r _mf; do
                if grep -lE "$_task_keywords" "$_mf" 2>/dev/null; then
                    printf '%s\n' "$_mf"
                fi
            done | head -5 || true)"
        if [ -n "$_found" ]; then
            _overlap_warning="경고: auto-memory에 태스크 특화 내용이 감지되었습니다."
            _overlap_files="$_found"
        fi
    fi

    if [ "$JSON_OUTPUT" = "1" ]; then
        _prog_mtime_json="null"
        [ -n "$_prog_mtime" ] && _prog_mtime_json="\"$_prog_mtime\""
        _handoff_mtime_json="null"
        [ -n "$_handoff_mtime" ] && _handoff_mtime_json="\"$_handoff_mtime\""
        _overlap_json="false"
        [ -n "$_overlap_warning" ] && _overlap_json="true"
        printf '{"progress_exists":%s,"progress_mtime":%s,"handoff_exists":%s,"handoff_mtime":%s,"auto_memory_overlap":%s,"checked_at":"%s"}\n' \
            "$_prog_exists" "$_prog_mtime_json" "$_handoff_exists" "$_handoff_mtime_json" \
            "$_overlap_json" "$_ts_now"
    else
        printf '=== 세션 브릿지 상태 ===\n'
        printf '\n[PROGRESS.md]\n'
        if [ "$_prog_exists" = "1" ]; then
            printf '  상태: 존재\n'
            printf '  마지막 수정: %s\n' "$_prog_mtime"
        else
            printf '  상태: 없음\n'
        fi

        printf '\n[SESSION-HANDOFF.md]\n'
        if [ "$_handoff_exists" = "1" ]; then
            printf '  상태: 존재\n'
            printf '  마지막 수정: %s\n' "$_handoff_mtime"
        else
            printf '  상태: 없음\n'
        fi

        printf '\n[auto-memory 역할 분리]\n'
        printf '  auto-memory는 암묵적 패턴, 세션 브릿지는 명시적 상태 담당\n'
        if [ -n "$_overlap_warning" ]; then
            printf '  ⚠️  %s\n' "$_overlap_warning"
            printf '%s\n' "$_overlap_files" | sed 's/^/     - /'
        else
            printf '  ✅ 역할 분리 정상\n'
        fi

        printf '\n확인 시각: %s\n' "$_ts_now"
    fi
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    create-progress)  cmd_create_progress ;;
    update-progress)  cmd_update_progress ;;
    create-handoff)   cmd_create_handoff ;;
    load-session)     cmd_load_session ;;
    status)           cmd_status ;;
    *)
        echo "오류: 알 수 없는 서브커맨드: $SUBCOMMAND" >&2
        echo "서브커맨드: create-progress | update-progress | create-handoff | load-session | status" >&2
        exit 2
        ;;
esac
