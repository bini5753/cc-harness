#!/bin/sh
# lifecycle/import.sh — 하네스 설정 패키지를 프로젝트로 가져오기
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh lifecycle/import.sh <package_file> [<project_dir>] [options]
#
# Options:
#   --mode <merge|overwrite>  가져오기 모드 (기본값: merge)
#   --include <components>    가져올 컴포넌트 목록 (쉼표 구분)
#   --exclude <components>    제외할 컴포넌트 목록 (쉼표 구분)
#   --dry-run                 실제 파일 작성 없이 가져올 항목만 표시
#   --json                    상태 메시지를 JSON으로 출력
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

_PACKAGE_FILE=""
_PROJECT_DIR=""
_MODE="merge"
_INCLUDE=""
_EXCLUDE=""
_DRY_RUN=0
_JSON_OUTPUT=0

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            mode)    _MODE="$_arg" ;;
            include) _INCLUDE="$_arg" ;;
            exclude) _EXCLUDE="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --mode)    _next_flag="mode" ;;
        --include) _next_flag="include" ;;
        --exclude) _next_flag="exclude" ;;
        --dry-run) _DRY_RUN=1 ;;
        --json)    _JSON_OUTPUT=1 ;;
        -*)
            printf '오류: 알 수 없는 플래그: %s\n' "$_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$_PACKAGE_FILE" ]; then
                _PACKAGE_FILE="$_arg"
            elif [ -z "$_PROJECT_DIR" ]; then
                _PROJECT_DIR="$_arg"
            else
                printf '오류: 예상치 못한 인수: %s\n' "$_arg" >&2
                exit 2
            fi
            ;;
    esac
done

# Validate required arg
if [ -z "$_PACKAGE_FILE" ]; then
    printf '사용법: sh lifecycle/import.sh <패키지_파일> [<프로젝트_디렉토리>] [옵션]\n' >&2
    printf '\n옵션:\n' >&2
    printf '  --mode <merge|overwrite>  가져오기 모드 (기본값: merge)\n' >&2
    printf '  --include <컴포넌트>       가져올 컴포넌트 목록 (쉼표 구분)\n' >&2
    printf '  --exclude <컴포넌트>       제외할 컴포넌트 목록 (쉼표 구분)\n' >&2
    printf '  --dry-run                 실제 파일 작성 없이 가져올 항목만 표시\n' >&2
    printf '  --json                    상태 메시지를 JSON으로 출력\n' >&2
    exit 2
fi

# Validate --mode value
case "$_MODE" in
    merge|overwrite) : ;;
    *)
        printf '오류: --mode는 merge 또는 overwrite여야 합니다: %s\n' "$_MODE" >&2
        exit 2
        ;;
esac

# Default project dir
if [ -z "$_PROJECT_DIR" ]; then
    _PROJECT_DIR="."
fi

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------

check_jq || exit 1

# ---------------------------------------------------------------------------
# Validate package file
# ---------------------------------------------------------------------------

if [ ! -f "$_PACKAGE_FILE" ]; then
    printf '오류: 패키지 파일이 존재하지 않습니다: %s\n' "$_PACKAGE_FILE" >&2
    exit 1
fi

# Canonicalize package file path
case "$_PACKAGE_FILE" in
    /*) : ;;
    *)  _PACKAGE_FILE="$(cd "$(dirname "$_PACKAGE_FILE")" && pwd)/$(basename "$_PACKAGE_FILE")" ;;
esac

# Validate JSON
if ! jq '.' "$_PACKAGE_FILE" >/dev/null 2>&1; then
    printf '오류: 패키지 파일이 유효한 JSON이 아닙니다: %s\n' "$_PACKAGE_FILE" >&2
    exit 1
fi

# Check required structure
_pkg_schema="$(jq -r '.metadata.schema_version // empty' "$_PACKAGE_FILE" 2>/dev/null)"
if [ -z "$_pkg_schema" ]; then
    printf '오류: 패키지 파일에 metadata.schema_version이 없습니다.\n' >&2
    printf '      이 파일은 lifecycle/export.sh로 생성된 패키지여야 합니다.\n' >&2
    exit 1
fi

# Check schema version compatibility (must be <= SCHEMA_VERSION "1.0.0")
# Simple string comparison works for semver "X.Y.Z" when major versions match
_schema_ok=0
case "$_pkg_schema" in
    "1.0.0") _schema_ok=1 ;;
    *)
        # Check if pkg schema > current: split and compare numerically
        _pkg_major="$(echo "$_pkg_schema" | cut -d. -f1)"
        _cur_major="$(echo "$SCHEMA_VERSION" | cut -d. -f1)"
        _pkg_minor="$(echo "$_pkg_schema" | cut -d. -f2)"
        _cur_minor="$(echo "$SCHEMA_VERSION" | cut -d. -f2)"
        _pkg_patch="$(echo "$_pkg_schema" | cut -d. -f3)"
        _cur_patch="$(echo "$SCHEMA_VERSION" | cut -d. -f3)"
        # If pkg schema > current schema, incompatible
        if [ "$_pkg_major" -gt "$_cur_major" ] 2>/dev/null; then
            _schema_ok=0
        elif [ "$_pkg_major" -lt "$_cur_major" ] 2>/dev/null; then
            _schema_ok=1
        elif [ "$_pkg_minor" -gt "$_cur_minor" ] 2>/dev/null; then
            _schema_ok=0
        elif [ "$_pkg_minor" -lt "$_cur_minor" ] 2>/dev/null; then
            _schema_ok=1
        elif [ "$_pkg_patch" -gt "$_cur_patch" ] 2>/dev/null; then
            _schema_ok=0
        else
            _schema_ok=1
        fi
        ;;
esac

if [ "$_schema_ok" -eq 0 ]; then
    printf '오류: 패키지 스키마 버전(%s)이 현재 지원 버전(%s)보다 높습니다.\n' \
        "$_pkg_schema" "$SCHEMA_VERSION" >&2
    printf '      최신 버전의 cc-harness로 업그레이드하세요.\n' >&2
    exit 1
fi

# Extract metadata
_pkg_harness_ver="$(jq -r '.metadata.harness_version // "unknown"' "$_PACKAGE_FILE" 2>/dev/null)"
_pkg_exported_at="$(jq -r '.metadata.exported_at // "unknown"' "$_PACKAGE_FILE" 2>/dev/null)"
_pkg_source_dir="$(jq -r '.metadata.source_project_dir // "unknown"' "$_PACKAGE_FILE" 2>/dev/null)"

# ---------------------------------------------------------------------------
# Validate project directory
# ---------------------------------------------------------------------------

if [ ! -d "$_PROJECT_DIR" ]; then
    printf '오류: 프로젝트 디렉토리가 존재하지 않습니다: %s\n' "$_PROJECT_DIR" >&2
    exit 1
fi
_PROJECT_DIR="$(cd "$_PROJECT_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Registry check
# ---------------------------------------------------------------------------

require_registry || exit 1
_REG="$HARNESS_REGISTRY_DIR"

# ---------------------------------------------------------------------------
# Component filter helper
# ---------------------------------------------------------------------------

_should_include() {
    _comp="$1"
    if [ -n "$_INCLUDE" ]; then
        echo ",$_INCLUDE," | grep -q ",$_comp," && return 0 || return 1
    fi
    if [ -n "$_EXCLUDE" ]; then
        echo ",$_EXCLUDE," | grep -q ",$_comp," && return 1 || return 0
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Component → directory mapping
# ---------------------------------------------------------------------------

_component_dir() {
    _ckey="$1"
    case "$_ckey" in
        guardrails)  echo "$_REG/guardrails" ;;
        security)    echo "$_REG/security" ;;
        cost)        echo "$_REG/profiles" ;;
        auto_mode)   echo "$_REG/auto-mode" ;;
        schedules)   echo "$_REG/schedules" ;;
        cloud_tasks) echo "$_REG/cloud-tasks" ;;
        cicd)        echo "$_REG/plan-capabilities" ;;
        *)           echo "" ;;
    esac
}

# ---------------------------------------------------------------------------
# Import counters (tracked via temp files to survive subshell boundaries)
# ---------------------------------------------------------------------------

_COUNTER_FILE="/tmp/import-counters-$$.txt"
_FILES_WRITTEN=0
_FILES_SKIPPED=0
_FILES_OVERWRITTEN=0
_COMPS_IMPORTED=0
printf '0 0 0 0\n' > "$_COUNTER_FILE"

_read_counters() {
    if [ -f "$_COUNTER_FILE" ]; then
        read -r _FILES_WRITTEN _FILES_SKIPPED _FILES_OVERWRITTEN _COMPS_IMPORTED < "$_COUNTER_FILE"
    fi
}

_write_counters() {
    printf '%d %d %d %d\n' \
        "$_FILES_WRITTEN" "$_FILES_SKIPPED" "$_FILES_OVERWRITTEN" "$_COMPS_IMPORTED" \
        > "$_COUNTER_FILE"
}

# ---------------------------------------------------------------------------
# File write helper: applies merge/overwrite logic
# _write_if_applicable <dest_file> <content>
# Updates counter file directly.
# ---------------------------------------------------------------------------

_write_if_applicable() {
    _dest="$1"
    _content="$2"

    _read_counters

    if [ "$_MODE" = "merge" ] && [ -f "$_dest" ]; then
        # Merge mode: skip existing files
        _FILES_SKIPPED=$((_FILES_SKIPPED + 1))
        _write_counters
        return 0
    fi

    # Create parent directory if needed
    _dest_dir="$(dirname "$_dest")"
    mkdir -p "$_dest_dir"

    if [ -f "$_dest" ]; then
        # Overwrite mode: file exists → count as overwritten
        printf '%s' "$_content" > "$_dest"
        _FILES_OVERWRITTEN=$((_FILES_OVERWRITTEN + 1))
    else
        # New file
        printf '%s' "$_content" > "$_dest"
        _FILES_WRITTEN=$((_FILES_WRITTEN + 1))
    fi
    _write_counters
}

# ---------------------------------------------------------------------------
# Dry-run file count helper
# _dryrun_count_component <json_key>: counts files in package component
# ---------------------------------------------------------------------------

_dryrun_count_component() {
    _dk="$1"
    _count="$(jq -r --arg k "$_dk" '.components[$k] // {} | keys | length' "$_PACKAGE_FILE" 2>/dev/null || echo 0)"
    printf '%d' "${_count:-0}"
}

_dryrun_count_project_section() {
    _dk="$1"
    _count="$(jq -r --arg k "$_dk" '.project[$k] // {} | keys | length' "$_PACKAGE_FILE" 2>/dev/null || echo 0)"
    printf '%d' "${_count:-0}"
}

# ---------------------------------------------------------------------------
# Dry-run mode
# ---------------------------------------------------------------------------

# ALL_COMP_KEYS: JSON keys in .components (import-side names)
_ALL_COMP_KEYS="guardrails security cost auto_mode schedules cloud_tasks cicd"

if [ "$_DRY_RUN" -eq 1 ]; then
    if [ "$_JSON_OUTPUT" -eq 1 ]; then
        _dry_components="[]"
        for _ck in $_ALL_COMP_KEYS; do
            _should_include "$_ck" || continue
            _fc="$(_dryrun_count_component "$_ck")"
            _dry_components="$(printf '%s' "$_dry_components" \
                | jq --arg c "$_ck" --argjson n "$_fc" '. + [{component: $c, files: $n}]')"
        done
        _h_cnt="$(_dryrun_count_project_section "hooks")"
        _c_cnt="$(_dryrun_count_project_section "commands")"
        _r_cnt="$(_dryrun_count_project_section "rules")"
        _a_cnt="$(_dryrun_count_project_section "agents")"
        printf '{"dry_run":true,"package_file":"%s","project_dir":"%s","mode":"%s","components":%s,"project":{"hooks":%d,"commands":%d,"rules":%d,"agents":%d}}\n' \
            "$_PACKAGE_FILE" "$_PROJECT_DIR" "$_MODE" \
            "$_dry_components" "$_h_cnt" "$_c_cnt" "$_r_cnt" "$_a_cnt"
    else
        echo "=== [dry-run] 가져올 항목 미리보기 ==="
        printf '  패키지 파일:   %s\n' "$_PACKAGE_FILE"
        printf '  프로젝트 디렉토리: %s\n' "$_PROJECT_DIR"
        printf '  가져오기 모드: %s\n' "$_MODE"
        printf '  내보낸 시각:   %s\n' "$_pkg_exported_at"
        printf '  원본 프로젝트: %s\n' "$_pkg_source_dir"
        echo ""
        echo "  레지스트리 컴포넌트:"
        for _ck in $_ALL_COMP_KEYS; do
            if _should_include "$_ck"; then
                _fc="$(_dryrun_count_component "$_ck")"
                _cdir="$(_component_dir "$_ck")"
                printf '    [포함] %-14s → %s  (%d개 파일)\n' "$_ck" "$_cdir" "$_fc"
            else
                printf '    [제외] %s\n' "$_ck"
            fi
        done
        echo ""
        echo "  프로젝트 파일:"
        printf '    hooks:    %d개  → %s/.claude/hooks/\n' \
            "$(_dryrun_count_project_section "hooks")" "$_PROJECT_DIR"
        printf '    commands: %d개  → %s/.claude/commands/\n' \
            "$(_dryrun_count_project_section "commands")" "$_PROJECT_DIR"
        printf '    rules:    %d개  → %s/.claude/rules/\n' \
            "$(_dryrun_count_project_section "rules")" "$_PROJECT_DIR"
        printf '    agents:   %d개  → %s/.claude/agents/\n' \
            "$(_dryrun_count_project_section "agents")" "$_PROJECT_DIR"
        echo ""
        echo "  실제 파일은 작성되지 않습니다 (dry-run 모드)."
    fi
    rm -f "$_COUNTER_FILE"
    exit 0
fi

# ---------------------------------------------------------------------------
# Print package summary (non-dry-run)
# ---------------------------------------------------------------------------

if [ "$_JSON_OUTPUT" -eq 0 ]; then
    echo "=== 하네스 설정 가져오기 ==="
    printf '  패키지 파일:   %s\n' "$_PACKAGE_FILE"
    printf '  프로젝트 디렉토리: %s\n' "$_PROJECT_DIR"
    printf '  가져오기 모드: %s\n' "$_MODE"
    printf '  패키지 버전:   %s (스키마 %s)\n' "$_pkg_harness_ver" "$_pkg_schema"
    printf '  내보낸 시각:   %s\n' "$_pkg_exported_at"
    printf '  원본 프로젝트: %s\n' "$_pkg_source_dir"
    echo ""
fi

# ---------------------------------------------------------------------------
# Pre-import safety snapshot
# ---------------------------------------------------------------------------

if [ "$_JSON_OUTPUT" -eq 0 ]; then
    printf '  안전 스냅샷 생성 중...'
fi

_snapshot_id="$(sh "$PROJECT_ROOT/checker/snapshot.sh" create "$_PROJECT_DIR" "pre-import" 2>/dev/null)" || {
    printf '\n오류: 스냅샷 생성에 실패했습니다. 가져오기를 중단합니다.\n' >&2
    rm -f "$_COUNTER_FILE"
    exit 1
}

if [ "$_JSON_OUTPUT" -eq 0 ]; then
    printf ' 완료\n'
    printf '  스냅샷 ID: %s\n' "$_snapshot_id"
    printf '  롤백하려면: sh checker/snapshot.sh restore "%s" "%s"\n' \
        "$_snapshot_id" "$_PROJECT_DIR"
    echo ""
fi

# ---------------------------------------------------------------------------
# Import registry components
# ---------------------------------------------------------------------------

_IMPORTED_COMPS=""

_import_component() {
    _ick="$1"   # JSON key in .components (e.g. "guardrails")
    _icdir="$2" # target directory in registry

    # Check if component exists in package
    _has_comp="$(jq -r --arg k "$_ick" 'if .components | has($k) then "yes" else "no" end' \
        "$_PACKAGE_FILE" 2>/dev/null)"
    [ "$_has_comp" = "yes" ] || return 0

    _should_include "$_ick" || return 0

    [ "$_JSON_OUTPUT" -eq 0 ] && printf '  %s 가져오는 중...' "$_ick"

    mkdir -p "$_icdir"

    # Iterate over keys in this component object
    _file_keys="$(jq -r --arg k "$_ick" '.components[$k] | keys[]' "$_PACKAGE_FILE" 2>/dev/null)"

    _comp_had_files=0
    printf '%s\n' "$_file_keys" | while IFS= read -r _fname; do
        [ -z "$_fname" ] && continue
        _comp_had_files=1
        _fcontent="$(jq -r --arg k "$_ick" --arg f "$_fname" '.components[$k][$f]' \
            "$_PACKAGE_FILE" 2>/dev/null)"
        _fdest="$_icdir/$_fname"
        _fdest_dir="$(dirname "$_fdest")"
        mkdir -p "$_fdest_dir"
        _write_if_applicable "$_fdest" "$_fcontent"
    done

    _read_counters
    _COMPS_IMPORTED=$((_COMPS_IMPORTED + 1))
    _write_counters

    _IMPORTED_COMPS="${_IMPORTED_COMPS} ${_ick}"
    [ "$_JSON_OUTPUT" -eq 0 ] && echo " 완료"
}

if [ "$_JSON_OUTPUT" -eq 0 ]; then
    echo "  --- 레지스트리 컴포넌트 ---"
fi

for _ck in $_ALL_COMP_KEYS; do
    _cdir="$(_component_dir "$_ck")"
    [ -n "$_cdir" ] || continue
    _import_component "$_ck" "$_cdir"
done

# ---------------------------------------------------------------------------
# Import project files
# ---------------------------------------------------------------------------

if [ "$_JSON_OUTPUT" -eq 0 ]; then
    echo "  --- 프로젝트 파일 ---"
fi

# Helper: import a project section (hooks, commands, rules, agents)
# $1 = JSON key under .project
# $2 = target directory
# $3 = "executable" (optional — set chmod +x on files)
_import_project_section() {
    _sec_key="$1"
    _sec_dir="$2"
    _sec_exec="${3:-}"

    _has_sec="$(jq -r --arg k "$_sec_key" 'if .project | has($k) then "yes" else "no" end' \
        "$_PACKAGE_FILE" 2>/dev/null)"
    [ "$_has_sec" = "yes" ] || return 0

    [ "$_JSON_OUTPUT" -eq 0 ] && printf '  %s 가져오는 중...' "$_sec_key"

    mkdir -p "$_sec_dir"

    _sec_keys="$(jq -r --arg k "$_sec_key" '.project[$k] | keys[]' "$_PACKAGE_FILE" 2>/dev/null)"

    printf '%s\n' "$_sec_keys" | while IFS= read -r _sfname; do
        [ -z "$_sfname" ] && continue
        _sfcontent="$(jq -r --arg k "$_sec_key" --arg f "$_sfname" '.project[$k][$f]' \
            "$_PACKAGE_FILE" 2>/dev/null)"
        _sfdest="$_sec_dir/$_sfname"
        _sfdest_dir="$(dirname "$_sfdest")"
        mkdir -p "$_sfdest_dir"

        # Determine whether we will write (for chmod)
        _will_write=0
        if [ "$_MODE" = "overwrite" ]; then
            _will_write=1
        elif [ ! -f "$_sfdest" ]; then
            _will_write=1
        fi

        _write_if_applicable "$_sfdest" "$_sfcontent"

        # Set executable permission for hook files
        if [ -n "$_sec_exec" ] && [ "$_will_write" -eq 1 ] && [ -f "$_sfdest" ]; then
            chmod +x "$_sfdest"
        fi
    done

    [ "$_JSON_OUTPUT" -eq 0 ] && echo " 완료"
}

_import_project_section "hooks"    "$_PROJECT_DIR/.claude/hooks"    "executable"
_import_project_section "commands" "$_PROJECT_DIR/.claude/commands"
_import_project_section "rules"    "$_PROJECT_DIR/.claude/rules"
_import_project_section "agents"   "$_PROJECT_DIR/.claude/agents"

# Also import project.config if present (to registry projects/ dir)
_has_config="$(jq -r 'if .project | has("config") then "yes" else "no" end' \
    "$_PACKAGE_FILE" 2>/dev/null)"
if [ "$_has_config" = "yes" ]; then
    _pkg_config_keys="$(jq -r '.project.config | keys[]' "$_PACKAGE_FILE" 2>/dev/null)"
    if [ -n "$_pkg_config_keys" ]; then
        [ "$_JSON_OUTPUT" -eq 0 ] && printf '  project config 가져오는 중...'
        _pid="$(basename "$_PROJECT_DIR" | tr ' /' '__' | tr -cd 'A-Za-z0-9_-')"
        _proj_reg_dir="$_REG/projects/$_pid"
        mkdir -p "$_proj_reg_dir"
        printf '%s\n' "$_pkg_config_keys" | while IFS= read -r _cfname; do
            [ -z "$_cfname" ] && continue
            _cfcontent="$(jq -r --arg f "$_cfname" '.project.config[$f]' \
                "$_PACKAGE_FILE" 2>/dev/null)"
            _cfdest="$_proj_reg_dir/$_cfname"
            _cfdest_dir="$(dirname "$_cfdest")"
            mkdir -p "$_cfdest_dir"
            _write_if_applicable "$_cfdest" "$_cfcontent"
        done
        [ "$_JSON_OUTPUT" -eq 0 ] && echo " 완료"
    fi
fi

# ---------------------------------------------------------------------------
# Read final counters
# ---------------------------------------------------------------------------

_read_counters

# ---------------------------------------------------------------------------
# Record import event to registry metrics
# ---------------------------------------------------------------------------

_ts_end="$(_utc_timestamp)"
_import_entry="{\"timestamp\":\"$_ts_end\",\"event\":\"import\",\"package_file\":\"$_PACKAGE_FILE\",\"project_dir\":\"$_PROJECT_DIR\",\"mode\":\"$_MODE\",\"snapshot_id\":\"$_snapshot_id\",\"files_written\":$_FILES_WRITTEN,\"files_skipped\":$_FILES_SKIPPED,\"files_overwritten\":$_FILES_OVERWRITTEN,\"dry_run\":false}"
registry_append_metric "import-history.jsonl" "$_import_entry"

# ---------------------------------------------------------------------------
# Summary output
# ---------------------------------------------------------------------------

_total_files=$((_FILES_WRITTEN + _FILES_OVERWRITTEN + _FILES_SKIPPED))

if [ "$_JSON_OUTPUT" -eq 1 ]; then
    printf '{"status":"success","snapshot_id":"%s","mode":"%s","files_written":%d,"files_overwritten":%d,"files_skipped":%d,"total_files":%d,"imported_at":"%s"}\n' \
        "$_snapshot_id" \
        "$_MODE" \
        "$_FILES_WRITTEN" \
        "$_FILES_OVERWRITTEN" \
        "$_FILES_SKIPPED" \
        "$_total_files" \
        "$_ts_end"
else
    echo ""
    echo "=== 가져오기 완료 ==="
    printf '  가져오기 모드:  %s\n' "$_MODE"
    printf '  신규 파일:     %d개\n' "$_FILES_WRITTEN"
    printf '  덮어쓴 파일:   %d개\n' "$_FILES_OVERWRITTEN"
    printf '  건너뛴 파일:   %d개\n' "$_FILES_SKIPPED"
    printf '  전체 파일:     %d개\n' "$_total_files"
    printf '  스냅샷 ID:     %s\n' "$_snapshot_id"
    printf '  완료 시각:     %s\n' "$_ts_end"
    echo ""
    echo "  문제가 있다면 다음 명령으로 롤백하세요:"
    printf '    sh checker/snapshot.sh restore "%s" "%s"\n' \
        "$_snapshot_id" "$_PROJECT_DIR"
fi

rm -f "$_COUNTER_FILE"

exit 0
