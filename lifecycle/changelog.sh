#!/bin/sh
# lifecycle/changelog.sh — 하네스 작업 발생 시 변경 사항을 changelog에 자동 기록
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh lifecycle/changelog.sh <subcommand> [options]
#
# Subcommands:
#   record <project_dir> <operation> <summary>  변경 이력 항목 추가
#   show   <project_dir> [--last N] [--json]    이력 조회
#   clear  <project_dir> [--before DATE]        이력 삭제
#   status <project_dir> [--json]               통계 표시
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
# Constants
# ---------------------------------------------------------------------------

VALID_OPERATIONS="init audit propagate export import uninstall migrate snapshot rollback learn scout auto-mode schedule cloud-setup"

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------

_usage() {
    cat >&2 <<'USAGE_EOF'
사용법: sh lifecycle/changelog.sh <서브커맨드> [옵션]

서브커맨드:
  record <project_dir> <operation> <summary>
      하네스 작업에 대한 변경 이력 항목을 추가합니다.
      유효한 operation 값:
        init, audit, propagate, export, import, uninstall,
        migrate, snapshot, rollback, learn, scout, auto-mode,
        schedule, cloud-setup

  show <project_dir> [--last N] [--json]
      변경 이력을 표시합니다.
        --last N   마지막 N개 항목만 표시
        --json     JSON 배열로 출력

  clear <project_dir> [--before DATE]
      변경 이력 항목을 삭제합니다.
        --before YYYY-MM-DD   해당 날짜 이전 항목만 삭제
        (옵션 없음)           모든 항목 삭제 (헤더 유지)

  status <project_dir> [--json]
      변경 이력 통계를 표시합니다.
        --json   JSON 형식으로 출력

종료 코드:
  0 = 성공
  1 = 오류
  2 = 사용법 오류
USAGE_EOF
    exit 2
}

# ---------------------------------------------------------------------------
# Helper: get changelog file path
# ---------------------------------------------------------------------------

_changelog_path() {
    # $1 = project_dir (already canonicalized)
    printf '%s/.claude/harness-changelog.md' "$1"
}

# ---------------------------------------------------------------------------
# Helper: ensure changelog file exists with header
# ---------------------------------------------------------------------------

_ensure_changelog() {
    _ec_file="$1"
    _ec_dir="$(dirname "$_ec_file")"

    if [ ! -d "$_ec_dir" ]; then
        printf '오류: .claude 디렉토리가 존재하지 않습니다: %s\n' "$_ec_dir" >&2
        return 1
    fi

    if [ ! -f "$_ec_file" ]; then
        printf '# cc-harness 변경 이력\n\n이 파일은 cc-harness에 의해 자동으로 관리됩니다.\n\n' > "$_ec_file"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Helper: validate operation
# ---------------------------------------------------------------------------

_validate_operation() {
    _vo_op="$1"
    _vo_found=0
    for _vo_valid in $VALID_OPERATIONS; do
        if [ "$_vo_valid" = "$_vo_op" ]; then
            _vo_found=1
            break
        fi
    done
    if [ "$_vo_found" -eq 0 ]; then
        printf '오류: 유효하지 않은 operation: %s\n' "$_vo_op" >&2
        printf '유효한 값: %s\n' "$VALID_OPERATIONS" >&2
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Helper: canonicalize project_dir
# ---------------------------------------------------------------------------

_canon_project_dir() {
    _cpd_path="$1"
    if [ ! -d "$_cpd_path" ]; then
        printf '오류: 프로젝트 디렉토리가 존재하지 않습니다: %s\n' "$_cpd_path" >&2
        return 1
    fi
    cd "$_cpd_path" && pwd
}

# ---------------------------------------------------------------------------
# Helper: parse entries from changelog into JSON array (requires jq)
# ---------------------------------------------------------------------------

_parse_entries() {
    _pe_changelog="$1"
    _pe_entries="[]"
    _pe_current_ts=""
    _pe_current_op=""
    _pe_current_summary=""

    while IFS= read -r _pe_line; do
        case "$_pe_line" in
            "## ["*)
                # Save previous entry before parsing new header
                if [ -n "$_pe_current_ts" ]; then
                    _pe_entries=$(printf '%s' "$_pe_entries" | jq \
                        --arg ts "$_pe_current_ts" \
                        --arg op "$_pe_current_op" \
                        --arg s "$_pe_current_summary" \
                        '. + [{timestamp: $ts, operation: $op, summary: $s}]')
                fi
                # Parse: ## [2026-04-04T12:00:00Z] operation
                _pe_current_ts=$(printf '%s' "$_pe_line" | sed 's/^## \[\(.*\)\] .*/\1/')
                _pe_current_op=$(printf '%s' "$_pe_line" | sed 's/^## \[.*\] //')
                _pe_current_summary=""
                ;;
            "")
                # Blank lines are separators — skip
                ;;
            *)
                if [ -n "$_pe_current_ts" ]; then
                    if [ -n "$_pe_current_summary" ]; then
                        _pe_current_summary="${_pe_current_summary}
${_pe_line}"
                    else
                        _pe_current_summary="$_pe_line"
                    fi
                fi
                ;;
        esac
    done < "$_pe_changelog"

    # Don't forget last entry
    if [ -n "$_pe_current_ts" ]; then
        _pe_entries=$(printf '%s' "$_pe_entries" | jq \
            --arg ts "$_pe_current_ts" \
            --arg op "$_pe_current_op" \
            --arg s "$_pe_current_summary" \
            '. + [{timestamp: $ts, operation: $op, summary: $s}]')
    fi

    printf '%s' "$_pe_entries"
}

# ---------------------------------------------------------------------------
# Subcommand: record
# ---------------------------------------------------------------------------

_cmd_record() {
    # Args: <project_dir> <operation> <summary>
    if [ "$#" -lt 3 ]; then
        printf '오류: record 서브커맨드에는 project_dir, operation, summary가 필요합니다.\n' >&2
        _usage
    fi

    _rec_project_dir="$1"
    _rec_operation="$2"
    # Remaining args form the summary (join with space)
    shift 2
    _rec_summary="$*"

    # Validate and canonicalize
    _rec_project_dir="$(_canon_project_dir "$_rec_project_dir")" || exit 1
    _validate_operation "$_rec_operation" || exit 1

    if [ -z "$_rec_summary" ]; then
        printf '오류: summary가 비어 있습니다.\n' >&2
        exit 1
    fi

    _rec_changelog="$(_changelog_path "$_rec_project_dir")"
    _ensure_changelog "$_rec_changelog" || exit 1

    _rec_ts="$(_utc_timestamp)"

    # Append entry
    printf '## [%s] %s\n\n%s\n\n' "$_rec_ts" "$_rec_operation" "$_rec_summary" >> "$_rec_changelog"

    # Also record to registry metric
    _rec_entry="{\"timestamp\":\"$_rec_ts\",\"event\":\"changelog.record\",\"project_dir\":\"$_rec_project_dir\",\"operation\":\"$_rec_operation\",\"summary\":\"$_rec_summary\"}"
    registry_append_metric "changelog.jsonl" "$_rec_entry"

    printf '변경 이력이 기록되었습니다: [%s] %s\n' "$_rec_ts" "$_rec_operation"
}

# ---------------------------------------------------------------------------
# Subcommand: show
# ---------------------------------------------------------------------------

_cmd_show() {
    # Args: <project_dir> [--last N] [--json]
    if [ "$#" -lt 1 ]; then
        printf '오류: show 서브커맨드에는 project_dir이 필요합니다.\n' >&2
        _usage
    fi

    _show_project_dir="$1"
    shift

    _show_last=0
    _show_json=0

    _show_next_flag=""
    for _show_arg in "$@"; do
        if [ -n "$_show_next_flag" ]; then
            case "$_show_next_flag" in
                last)
                    # Validate N is a positive integer
                    case "$_show_arg" in
                        *[!0-9]*)
                            printf '오류: --last 인수는 양의 정수여야 합니다: %s\n' "$_show_arg" >&2
                            exit 2
                            ;;
                    esac
                    _show_last="$_show_arg"
                    ;;
            esac
            _show_next_flag=""
            continue
        fi
        case "$_show_arg" in
            --last) _show_next_flag="last" ;;
            --json) _show_json=1 ;;
            *)
                printf '오류: 알 수 없는 플래그: %s\n' "$_show_arg" >&2
                exit 2
                ;;
        esac
    done

    _show_project_dir="$(_canon_project_dir "$_show_project_dir")" || exit 1
    _show_changelog="$(_changelog_path "$_show_project_dir")"

    if [ ! -f "$_show_changelog" ]; then
        if [ "$_show_json" -eq 1 ]; then
            printf '[]\n'
        else
            printf '변경 이력 파일이 없습니다: %s\n' "$_show_changelog"
        fi
        exit 0
    fi

    check_jq || exit 1

    _show_all_entries="$(_parse_entries "$_show_changelog")"

    # Apply --last N filter
    if [ "$_show_last" -gt 0 ]; then
        _show_all_entries=$(printf '%s' "$_show_all_entries" | jq --argjson n "$_show_last" '.[-$n:]')
    fi

    if [ "$_show_json" -eq 1 ]; then
        printf '%s\n' "$_show_all_entries"
        exit 0
    fi

    # Human-readable output
    _show_count=$(printf '%s' "$_show_all_entries" | jq 'length')
    if [ "$_show_count" -eq 0 ]; then
        echo "변경 이력이 없습니다."
        exit 0
    fi

    printf '=== cc-harness 변경 이력 (%d개) ===\n\n' "$_show_count"

    # Iterate entries and print
    _show_idx=0
    while [ "$_show_idx" -lt "$_show_count" ]; do
        _show_ts=$(printf '%s' "$_show_all_entries" | jq -r ".[$_show_idx].timestamp")
        _show_op=$(printf '%s' "$_show_all_entries" | jq -r ".[$_show_idx].operation")
        _show_sum=$(printf '%s' "$_show_all_entries" | jq -r ".[$_show_idx].summary")
        printf '## [%s] %s\n\n%s\n\n' "$_show_ts" "$_show_op" "$_show_sum"
        _show_idx=$((_show_idx + 1))
    done
}

# ---------------------------------------------------------------------------
# Subcommand: clear
# ---------------------------------------------------------------------------

_cmd_clear() {
    # Args: <project_dir> [--before DATE]
    if [ "$#" -lt 1 ]; then
        printf '오류: clear 서브커맨드에는 project_dir이 필요합니다.\n' >&2
        _usage
    fi

    _clear_project_dir="$1"
    shift

    _clear_before=""

    _clear_next_flag=""
    for _clear_arg in "$@"; do
        if [ -n "$_clear_next_flag" ]; then
            case "$_clear_next_flag" in
                before)
                    # Validate YYYY-MM-DD format
                    case "$_clear_arg" in
                        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) : ;;
                        *)
                            printf '오류: --before 날짜 형식이 올바르지 않습니다 (YYYY-MM-DD): %s\n' "$_clear_arg" >&2
                            exit 2
                            ;;
                    esac
                    _clear_before="$_clear_arg"
                    ;;
            esac
            _clear_next_flag=""
            continue
        fi
        case "$_clear_arg" in
            --before) _clear_next_flag="before" ;;
            *)
                printf '오류: 알 수 없는 플래그: %s\n' "$_clear_arg" >&2
                exit 2
                ;;
        esac
    done

    _clear_project_dir="$(_canon_project_dir "$_clear_project_dir")" || exit 1
    _clear_changelog="$(_changelog_path "$_clear_project_dir")"

    if [ ! -f "$_clear_changelog" ]; then
        printf '변경 이력 파일이 없습니다: %s\n' "$_clear_changelog"
        exit 0
    fi

    if [ -z "$_clear_before" ]; then
        # Clear all: rewrite with header only
        printf '# cc-harness 변경 이력\n\n이 파일은 cc-harness에 의해 자동으로 관리됩니다.\n\n' > "$_clear_changelog"
        printf '모든 변경 이력이 삭제되었습니다.\n'
        exit 0
    fi

    # Clear entries before date: rebuild file keeping entries on/after threshold
    # Use a temp file approach, POSIX-safe
    _clear_tmp="$(mktemp)"

    # Write header first
    printf '# cc-harness 변경 이력\n\n이 파일은 cc-harness에 의해 자동으로 관리됩니다.\n\n' > "$_clear_tmp"

    # Read original, collect entries that should be kept (date >= threshold)
    # We buffer each entry as we find it; only flush if the timestamp date >= threshold
    _clear_buf_header=""
    _clear_buf_lines=""
    _clear_in_entry=0
    _clear_removed=0
    _clear_kept=0

    while IFS= read -r _clear_line; do
        case "$_clear_line" in
            "## ["*)
                # Flush previous buffered entry if any
                if [ "$_clear_in_entry" -eq 1 ]; then
                    # Extract date from buffered header (first 10 chars of timestamp)
                    _clear_buf_date=$(printf '%s' "$_clear_buf_header" | sed 's/^## \[\(.\{10\}\).*/\1/')
                    if [ "$_clear_buf_date" \< "$_clear_before" ]; then
                        # Date is before threshold — discard
                        _clear_removed=$((_clear_removed + 1))
                    else
                        # Keep this entry
                        printf '%s\n\n' "$_clear_buf_header" >> "$_clear_tmp"
                        if [ -n "$_clear_buf_lines" ]; then
                            printf '%s\n\n' "$_clear_buf_lines" >> "$_clear_tmp"
                        fi
                        _clear_kept=$((_clear_kept + 1))
                    fi
                fi
                # Start new entry
                _clear_buf_header="$_clear_line"
                _clear_buf_lines=""
                _clear_in_entry=1
                ;;
            "")
                # Blank line inside an entry — skip; we add them on flush
                ;;
            *)
                if [ "$_clear_in_entry" -eq 1 ]; then
                    if [ -n "$_clear_buf_lines" ]; then
                        _clear_buf_lines="${_clear_buf_lines}
${_clear_line}"
                    else
                        _clear_buf_lines="$_clear_line"
                    fi
                fi
                ;;
        esac
    done < "$_clear_changelog"

    # Flush last buffered entry
    if [ "$_clear_in_entry" -eq 1 ] && [ -n "$_clear_buf_header" ]; then
        _clear_buf_date=$(printf '%s' "$_clear_buf_header" | sed 's/^## \[\(.\{10\}\).*/\1/')
        if [ "$_clear_buf_date" \< "$_clear_before" ]; then
            _clear_removed=$((_clear_removed + 1))
        else
            printf '%s\n\n' "$_clear_buf_header" >> "$_clear_tmp"
            if [ -n "$_clear_buf_lines" ]; then
                printf '%s\n\n' "$_clear_buf_lines" >> "$_clear_tmp"
            fi
            _clear_kept=$((_clear_kept + 1))
        fi
    fi

    mv "$_clear_tmp" "$_clear_changelog"
    printf '%s 이전 항목 %d개 삭제, %d개 유지되었습니다.\n' "$_clear_before" "$_clear_removed" "$_clear_kept"
}

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------

_cmd_status() {
    # Args: <project_dir> [--json]
    if [ "$#" -lt 1 ]; then
        printf '오류: status 서브커맨드에는 project_dir이 필요합니다.\n' >&2
        _usage
    fi

    _stat_project_dir="$1"
    shift

    _stat_json=0

    for _stat_arg in "$@"; do
        case "$_stat_arg" in
            --json) _stat_json=1 ;;
            *)
                printf '오류: 알 수 없는 플래그: %s\n' "$_stat_arg" >&2
                exit 2
                ;;
        esac
    done

    _stat_project_dir="$(_canon_project_dir "$_stat_project_dir")" || exit 1
    _stat_changelog="$(_changelog_path "$_stat_project_dir")"

    if [ ! -f "$_stat_changelog" ]; then
        if [ "$_stat_json" -eq 1 ]; then
            printf '{"total_entries":0,"last_entry_at":null,"top_operations":[]}\n'
        else
            echo "변경 이력 파일이 없습니다."
        fi
        exit 0
    fi

    check_jq || exit 1

    _stat_entries="$(_parse_entries "$_stat_changelog")"
    _stat_total=$(printf '%s' "$_stat_entries" | jq 'length')

    if [ "$_stat_total" -eq 0 ]; then
        if [ "$_stat_json" -eq 1 ]; then
            printf '{"total_entries":0,"last_entry_at":null,"top_operations":[]}\n'
        else
            echo "변경 이력이 없습니다."
        fi
        exit 0
    fi

    # Last entry timestamp
    _stat_last_ts=$(printf '%s' "$_stat_entries" | jq -r '.[-1].timestamp')

    # Top 3 operations (count occurrences, sort descending, take top 3)
    _stat_top_ops=$(printf '%s' "$_stat_entries" | jq '[
        group_by(.operation)[] |
        {op: .[0].operation, count: length}
    ] | sort_by(-.count) | .[0:3]')

    if [ "$_stat_json" -eq 1 ]; then
        jq -n \
            --argjson total "$_stat_total" \
            --arg last "$_stat_last_ts" \
            --argjson top "$_stat_top_ops" \
            '{total_entries: $total, last_entry_at: $last, top_operations: $top}'
        exit 0
    fi

    # Human-readable output
    echo "=== cc-harness 변경 이력 통계 ==="
    printf '  총 항목 수:     %d개\n' "$_stat_total"
    printf '  마지막 기록:    %s\n' "$_stat_last_ts"
    echo ""
    echo "  상위 3개 작업:"

    _stat_op_count=$(printf '%s' "$_stat_top_ops" | jq 'length')
    _stat_i=0
    while [ "$_stat_i" -lt "$_stat_op_count" ]; do
        _stat_op_name=$(printf '%s' "$_stat_top_ops" | jq -r ".[$_stat_i].op")
        _stat_op_cnt=$(printf '%s' "$_stat_top_ops" | jq -r ".[$_stat_i].count")
        printf '    %d. %-15s %d회\n' "$((_stat_i + 1))" "$_stat_op_name" "$_stat_op_cnt"
        _stat_i=$((_stat_i + 1))
    done
    echo ""
}

# ---------------------------------------------------------------------------
# Main dispatch
# ---------------------------------------------------------------------------

if [ "$#" -lt 1 ]; then
    _usage
fi

_subcmd="$1"
shift

case "$_subcmd" in
    record)  _cmd_record "$@" ;;
    show)    _cmd_show "$@" ;;
    clear)   _cmd_clear "$@" ;;
    status)  _cmd_status "$@" ;;
    -h|--help|help) _usage ;;
    *)
        printf '오류: 알 수 없는 서브커맨드: %s\n' "$_subcmd" >&2
        _usage
        ;;
esac

exit 0
