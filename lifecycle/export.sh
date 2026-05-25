#!/bin/sh
# lifecycle/export.sh — 하네스 설정을 이식 가능한 JSON 패키지로 내보내기
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh lifecycle/export.sh [<project_dir>] [options]
#
# Options:
#   --output <path>         출력 파일 경로 (기본값: harness-export.json)
#   --include <components>  내보낼 컴포넌트 목록 (쉼표 구분)
#   --exclude <components>  제외할 컴포넌트 목록 (쉼표 구분)
#   --dry-run               실제 파일 작성 없이 내보낼 항목만 표시
#   --json                  상태 메시지를 JSON으로 출력
#
# 컴포넌트: guardrails,security,cost,auto-mode,schedules,cloud-tasks,cicd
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
OUTPUT_PATH="harness-export.json"
INCLUDE_LIST=""
EXCLUDE_LIST=""
DRY_RUN=0
JSON_OUTPUT=0

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            output)  OUTPUT_PATH="$_arg" ;;
            include) INCLUDE_LIST="$_arg" ;;
            exclude) EXCLUDE_LIST="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --output)   _next_flag="output" ;;
        --include)  _next_flag="include" ;;
        --exclude)  _next_flag="exclude" ;;
        --dry-run)  DRY_RUN=1 ;;
        --json)     JSON_OUTPUT=1 ;;
        -*)
            printf '오류: 알 수 없는 플래그: %s\n' "$_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            else
                printf '오류: 예상치 못한 인수: %s\n' "$_arg" >&2
                exit 2
            fi
            ;;
    esac
done

# Default project dir
if [ -z "$PROJ_DIR" ]; then
    PROJ_DIR="."
fi

# Canonicalize project dir
if [ ! -d "$PROJ_DIR" ]; then
    printf '오류: 프로젝트 디렉토리가 존재하지 않습니다: %s\n' "$PROJ_DIR" >&2
    exit 1
fi
PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# Resolve output path: if not absolute, make it relative to cwd at invocation
case "$OUTPUT_PATH" in
    /*) : ;;
    *)  OUTPUT_PATH="$(pwd)/$OUTPUT_PATH" ;;
esac

# ---------------------------------------------------------------------------
# Dependency check
# ---------------------------------------------------------------------------

check_jq || exit 1

# ---------------------------------------------------------------------------
# Registry check
# ---------------------------------------------------------------------------

require_registry || exit 1

_REG="$HARNESS_REGISTRY_DIR"

# ---------------------------------------------------------------------------
# Component filter helpers
# ---------------------------------------------------------------------------

# ALL_COMPONENTS: canonical list
ALL_COMPONENTS="guardrails security cost auto-mode schedules cloud-tasks cicd"

# _component_enabled: returns 0 if component $1 should be exported
_component_enabled() {
    _cname="$1"

    # If --include is set, only allow listed components
    if [ -n "$INCLUDE_LIST" ]; then
        _found=0
        # Replace commas with newlines for iteration
        _old_ifs="$IFS"
        IFS=","
        for _item in $INCLUDE_LIST; do
            IFS="$_old_ifs"
            if [ "$_item" = "$_cname" ]; then
                _found=1
                break
            fi
            IFS=","
        done
        IFS="$_old_ifs"
        [ "$_found" -eq 1 ] || return 1
    fi

    # If --exclude is set, skip listed components
    if [ -n "$EXCLUDE_LIST" ]; then
        _old_ifs2="$IFS"
        IFS=","
        for _item in $EXCLUDE_LIST; do
            IFS="$_old_ifs2"
            if [ "$_item" = "$_cname" ]; then
                return 1
            fi
            IFS=","
        done
        IFS="$_old_ifs2"
    fi

    return 0
}

# ---------------------------------------------------------------------------
# File serialization helpers
# ---------------------------------------------------------------------------

# _serialize_dir_to_json: serialize all files in a directory as JSON object
# $1 = directory path
# Outputs JSON object: { "filename": "content", ... }
_serialize_dir_to_json() {
    _dir="$1"
    _result="{}"
    if [ -d "$_dir" ]; then
        for _f in "$_dir"/*; do
            [ -f "$_f" ] || continue
            _fname="$(basename "$_f")"
            _content="$(cat "$_f")"
            _result="$(printf '%s' "$_result" | jq --arg k "$_fname" --arg v "$_content" '. + {($k): $v}')"
        done
    fi
    printf '%s' "$_result"
}

# _serialize_dir_recursive: serialize all files in a directory tree
# $1 = base directory path
# $2 = prefix for keys (relative path prefix)
# Outputs JSON object: { "subdir/filename": "content", ... }
_serialize_dir_recursive() {
    _base="$1"
    _prefix="${2:-}"
    _result="{}"
    if [ -d "$_base" ]; then
        for _f in "$_base"/*; do
            [ -e "$_f" ] || continue
            _basename="$(basename "$_f")"
            if [ -d "$_f" ]; then
                _sub_result="$(_serialize_dir_recursive "$_f" "${_prefix}${_basename}/")"
                _result="$(printf '%s' "$_result" | jq --argjson sub "$_sub_result" '. * $sub')"
            elif [ -f "$_f" ]; then
                _key="${_prefix}${_basename}"
                _content="$(cat "$_f")"
                _result="$(printf '%s' "$_result" | jq --arg k "$_key" --arg v "$_content" '. + {($k): $v}')"
            fi
        done
    fi
    printf '%s' "$_result"
}

# _count_files_in_dir: count regular files in a directory (non-recursive)
_count_files_in_dir() {
    _cdir="$1"
    _cnt=0
    if [ -d "$_cdir" ]; then
        for _ff in "$_cdir"/*; do
            [ -f "$_ff" ] && _cnt=$((_cnt + 1))
        done
    fi
    printf '%d' "$_cnt"
}

# _count_files_recursive: count regular files recursively
_count_files_recursive() {
    _cdir="$1"
    _cnt=0
    if [ -d "$_cdir" ]; then
        for _ff in "$_cdir"/*; do
            [ -e "$_ff" ] || continue
            if [ -d "$_ff" ]; then
                _sub="$(_count_files_recursive "$_ff")"
                _cnt=$((_cnt + _sub))
            elif [ -f "$_ff" ]; then
                _cnt=$((_cnt + 1))
            fi
        done
    fi
    printf '%d' "$_cnt"
}

# ---------------------------------------------------------------------------
# Derive project ID
# ---------------------------------------------------------------------------

_pid="$(basename "$PROJ_DIR" | tr ' /' '__' | tr -cd 'A-Za-z0-9_-')"

# ---------------------------------------------------------------------------
# Dry-run mode: list what would be exported
# ---------------------------------------------------------------------------

if [ "$DRY_RUN" -eq 1 ]; then
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _dry_components="[]"
        for _c in $ALL_COMPONENTS; do
            _component_enabled "$_c" || continue
            _dry_components="$(printf '%s' "$_dry_components" | jq --arg c "$_c" '. + [$c]')"
        done

        # Project sections
        _project_hooks_count="$(_count_files_in_dir "$PROJ_DIR/.claude/hooks")"
        _project_commands_count=0
        if [ -d "$PROJ_DIR/.claude/commands" ]; then
            for _cmdf in "$PROJ_DIR/.claude/commands"/harness-*; do
                [ -f "$_cmdf" ] && _project_commands_count=$((_project_commands_count + 1))
            done
        fi
        _project_rules_count="$(_count_files_in_dir "$PROJ_DIR/.claude/rules")"
        _project_agents_count="$(_count_files_in_dir "$PROJ_DIR/.claude/agents")"

        printf '{"dry_run":true,"project_dir":"%s","output_path":"%s","components":%s,"project":{"hooks":%d,"commands":%d,"rules":%d,"agents":%d}}\n' \
            "$PROJ_DIR" "$OUTPUT_PATH" "$_dry_components" \
            "$_project_hooks_count" "$_project_commands_count" \
            "$_project_rules_count" "$_project_agents_count"
    else
        echo "=== [dry-run] 내보낼 항목 미리보기 ==="
        echo "  프로젝트:    $PROJ_DIR"
        echo "  출력 파일:   $OUTPUT_PATH"
        echo ""
        echo "  레지스트리 컴포넌트:"
        for _c in $ALL_COMPONENTS; do
            if _component_enabled "$_c"; then
                case "$_c" in
                    guardrails)  _cdir="$_REG/guardrails" ;;
                    security)    _cdir="$_REG/security" ;;
                    cost)        _cdir="$_REG/profiles" ;;
                    auto-mode)   _cdir="$_REG/auto-mode" ;;
                    schedules)   _cdir="$_REG/schedules" ;;
                    cloud-tasks) _cdir="$_REG/cloud-tasks" ;;
                    cicd)        _cdir="$_REG/ci-templates" ;;
                    *)           _cdir="" ;;
                esac
                _fcnt="$(_count_files_recursive "$_cdir")"
                printf '    [포함] %-14s — 파일 %d개\n' "$_c" "$_fcnt"
            else
                printf '    [제외] %s\n' "$_c"
            fi
        done
        echo ""
        echo "  프로젝트 파일:"
        _hooks_cnt="$(_count_files_in_dir "$PROJ_DIR/.claude/hooks")"
        printf '    hooks:    %d개\n' "$_hooks_cnt"
        _cmd_cnt=0
        if [ -d "$PROJ_DIR/.claude/commands" ]; then
            for _cmdf in "$PROJ_DIR/.claude/commands"/harness-*; do
                [ -f "$_cmdf" ] && _cmd_cnt=$((_cmd_cnt + 1))
            done
        fi
        printf '    commands: %d개 (harness-* 한정)\n' "$_cmd_cnt"
        _rules_cnt="$(_count_files_in_dir "$PROJ_DIR/.claude/rules")"
        printf '    rules:    %d개\n' "$_rules_cnt"
        _agents_cnt="$(_count_files_in_dir "$PROJ_DIR/.claude/agents")"
        printf '    agents:   %d개\n' "$_agents_cnt"
        echo ""
        echo "  실제 파일은 작성되지 않습니다 (dry-run 모드)."
    fi
    exit 0
fi

# ---------------------------------------------------------------------------
# Build export package
# ---------------------------------------------------------------------------

_ts="$(_utc_timestamp)"

if [ "$JSON_OUTPUT" -eq 0 ]; then
    echo "=== 하네스 설정 내보내기 ==="
    echo "  프로젝트:  $PROJ_DIR"
    echo "  출력 파일: $OUTPUT_PATH"
    echo "  시작 시각: $_ts"
    echo ""
fi

# 1. metadata
_metadata="$(jq -n \
    --arg hv "$HARNESS_VERSION" \
    --arg sv "$SCHEMA_VERSION" \
    --arg ts "$_ts" \
    --arg src "$PROJ_DIR" \
    '{harness_version: $hv, schema_version: $sv, exported_at: $ts, source_project_dir: $src}')"

# 2. components object
_components="{}"
_included_components=""

# --- guardrails ---
if _component_enabled "guardrails"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  guardrails 수집 중...'
    _guardrails_data="$(_serialize_dir_recursive "$_REG/guardrails")"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_guardrails_data" '. + {guardrails: $v}')"
    _included_components="${_included_components} guardrails"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- security ---
if _component_enabled "security"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  security 수집 중...'
    _security_data="{}"
    # Include all security files except the append-only audit log
    for _sf in "$_REG/security"/*; do
        [ -f "$_sf" ] || continue
        _sfname="$(basename "$_sf")"
        # Skip binary or large audit logs; include JSON configs
        case "$_sfname" in
            *.jsonl) continue ;;
        esac
        _sfcontent="$(cat "$_sf")"
        _security_data="$(printf '%s' "$_security_data" | jq --arg k "$_sfname" --arg v "$_sfcontent" '. + {($k): $v}')"
    done
    _components="$(printf '%s' "$_components" | jq --argjson v "$_security_data" '. + {security: $v}')"
    _included_components="${_included_components} security"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- cost ---
if _component_enabled "cost"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  cost 수집 중...'
    _cost_data="$(_serialize_dir_recursive "$_REG/profiles")"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_cost_data" '. + {cost: $v}')"
    _included_components="${_included_components} cost"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- auto-mode ---
if _component_enabled "auto-mode"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  auto-mode 수집 중...'
    _automode_data="$(_serialize_dir_recursive "$_REG/auto-mode")"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_automode_data" '. + {auto_mode: $v}')"
    _included_components="${_included_components} auto-mode"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- schedules ---
if _component_enabled "schedules"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  schedules 수집 중...'
    _schedules_data="$(_serialize_dir_recursive "$_REG/schedules")"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_schedules_data" '. + {schedules: $v}')"
    _included_components="${_included_components} schedules"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- cloud-tasks ---
if _component_enabled "cloud-tasks"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  cloud-tasks 수집 중...'
    _cloudtasks_data="$(_serialize_dir_recursive "$_REG/cloud-tasks")"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_cloudtasks_data" '. + {cloud_tasks: $v}')"
    _included_components="${_included_components} cloud-tasks"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# --- cicd ---
if _component_enabled "cicd"; then
    [ "$JSON_OUTPUT" -eq 0 ] && printf '  cicd 수집 중...'
    _cicd_data="$(_serialize_dir_recursive "$_REG/ci-templates")"
    # Also include plan-capabilities
    _plancap_data="$(_serialize_dir_to_json "$_REG/plan-capabilities")"
    _cicd_data="$(printf '%s' "$_cicd_data" | jq --argjson pc "$_plancap_data" '. + {"plan-capabilities": $pc}')"
    _components="$(printf '%s' "$_components" | jq --argjson v "$_cicd_data" '. + {cicd: $v}')"
    _included_components="${_included_components} cicd"
    [ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"
fi

# 3. project config from registry
[ "$JSON_OUTPUT" -eq 0 ] && printf '  project config 수집 중...'
_proj_config="{}"
_proj_reg_dir="$_REG/projects/$_pid"
if [ -d "$_proj_reg_dir" ]; then
    _proj_config="$(_serialize_dir_recursive "$_proj_reg_dir")"
fi

# 4. hooks (.claude/hooks/)
[ "$JSON_OUTPUT" -eq 0 ] && echo ""
[ "$JSON_OUTPUT" -eq 0 ] && printf '  hooks 수집 중...'
_hooks_obj="{}"
_hooks_dir="$PROJ_DIR/.claude/hooks"
if [ -d "$_hooks_dir" ]; then
    for _hf in "$_hooks_dir"/*; do
        [ -f "$_hf" ] || continue
        _hfname="$(basename "$_hf")"
        _hfcontent="$(cat "$_hf")"
        _hooks_obj="$(printf '%s' "$_hooks_obj" | jq --arg k "$_hfname" --arg v "$_hfcontent" '. + {($k): $v}')"
    done
fi
[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# 5. commands (.claude/commands/ — harness-* only)
[ "$JSON_OUTPUT" -eq 0 ] && printf '  commands 수집 중...'
_commands_obj="{}"
_commands_dir="$PROJ_DIR/.claude/commands"
if [ -d "$_commands_dir" ]; then
    for _cf in "$_commands_dir"/harness-*; do
        [ -f "$_cf" ] || continue
        _cfname="$(basename "$_cf")"
        _cfcontent="$(cat "$_cf")"
        _commands_obj="$(printf '%s' "$_commands_obj" | jq --arg k "$_cfname" --arg v "$_cfcontent" '. + {($k): $v}')"
    done
fi
[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# 6. rules (.claude/rules/)
[ "$JSON_OUTPUT" -eq 0 ] && printf '  rules 수집 중...'
_rules_obj="{}"
_rules_dir="$PROJ_DIR/.claude/rules"
if [ -d "$_rules_dir" ]; then
    for _rf in "$_rules_dir"/*; do
        [ -f "$_rf" ] || continue
        _rfname="$(basename "$_rf")"
        _rfcontent="$(cat "$_rf")"
        _rules_obj="$(printf '%s' "$_rules_obj" | jq --arg k "$_rfname" --arg v "$_rfcontent" '. + {($k): $v}')"
    done
fi
[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# 7. agents (.claude/agents/)
[ "$JSON_OUTPUT" -eq 0 ] && printf '  agents 수집 중...'
_agents_obj="{}"
_agents_dir="$PROJ_DIR/.claude/agents"
if [ -d "$_agents_dir" ]; then
    for _af in "$_agents_dir"/*; do
        [ -f "$_af" ] || continue
        _afname="$(basename "$_af")"
        _afcontent="$(cat "$_af")"
        _agents_obj="$(printf '%s' "$_agents_obj" | jq --arg k "$_afname" --arg v "$_afcontent" '. + {($k): $v}')"
    done
fi
[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# ---------------------------------------------------------------------------
# Assemble final JSON package
# ---------------------------------------------------------------------------

[ "$JSON_OUTPUT" -eq 0 ] && printf '  JSON 패키지 조립 중...'

_export_json="$(jq -n \
    --argjson metadata "$_metadata" \
    --argjson components "$_components" \
    --argjson proj_config "$_proj_config" \
    --argjson hooks "$_hooks_obj" \
    --argjson commands "$_commands_obj" \
    --argjson rules "$_rules_obj" \
    --argjson agents "$_agents_obj" \
    '{
        metadata: $metadata,
        components: $components,
        project: {
            config: $proj_config,
            hooks: $hooks,
            commands: $commands,
            rules: $rules,
            agents: $agents
        }
    }')"

[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# ---------------------------------------------------------------------------
# Write output file
# ---------------------------------------------------------------------------

[ "$JSON_OUTPUT" -eq 0 ] && printf '  파일 저장 중...'

_output_dir="$(dirname "$OUTPUT_PATH")"
if [ ! -d "$_output_dir" ]; then
    printf '\n오류: 출력 디렉토리가 존재하지 않습니다: %s\n' "$_output_dir" >&2
    exit 1
fi

printf '%s\n' "$_export_json" > "$OUTPUT_PATH"

[ "$JSON_OUTPUT" -eq 0 ] && echo " 완료"

# ---------------------------------------------------------------------------
# Compute summary stats
# ---------------------------------------------------------------------------

_file_size=""
if command -v wc >/dev/null 2>&1; then
    _file_size="$(wc -c < "$OUTPUT_PATH" | tr -d ' ')"
fi

_comp_count=0
for _c in $ALL_COMPONENTS; do
    _component_enabled "$_c" && _comp_count=$((_comp_count + 1)) || true
done

_hooks_exported="$(printf '%s' "$_hooks_obj" | jq 'keys | length' 2>/dev/null || echo 0)"
_commands_exported="$(printf '%s' "$_commands_obj" | jq 'keys | length' 2>/dev/null || echo 0)"
_rules_exported="$(printf '%s' "$_rules_obj" | jq 'keys | length' 2>/dev/null || echo 0)"
_agents_exported="$(printf '%s' "$_agents_obj" | jq 'keys | length' 2>/dev/null || echo 0)"

# ---------------------------------------------------------------------------
# Record export event to registry metrics
# ---------------------------------------------------------------------------

_metric_entry="{\"timestamp\":\"$_ts\",\"event\":\"export\",\"project_dir\":\"$PROJ_DIR\",\"project_id\":\"$_pid\",\"output_path\":\"$OUTPUT_PATH\",\"component_count\":$_comp_count,\"dry_run\":false}"
registry_append_metric "export-history.jsonl" "$_metric_entry"

# ---------------------------------------------------------------------------
# Output summary
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" -eq 1 ]; then
    printf '{"status":"success","output_path":"%s","file_size_bytes":%s,"exported_at":"%s","component_count":%d,"project":{"hooks":%s,"commands":%s,"rules":%s,"agents":%s}}\n' \
        "$OUTPUT_PATH" \
        "${_file_size:-0}" \
        "$_ts" \
        "$_comp_count" \
        "$_hooks_exported" \
        "$_commands_exported" \
        "$_rules_exported" \
        "$_agents_exported"
else
    echo ""
    echo "=== 내보내기 완료 ==="
    printf '  출력 파일:  %s\n' "$OUTPUT_PATH"
    if [ -n "$_file_size" ]; then
        printf '  파일 크기:  %s bytes\n' "$_file_size"
    fi
    printf '  내보낸 시각: %s\n' "$_ts"
    printf '  레지스트리 컴포넌트: %d개\n' "$_comp_count"
    printf '  hooks:    %s개\n' "$_hooks_exported"
    printf '  commands: %s개 (harness-* 한정)\n' "$_commands_exported"
    printf '  rules:    %s개\n' "$_rules_exported"
    printf '  agents:   %s개\n' "$_agents_exported"
    echo ""
    echo "  다른 프로젝트에서 가져오려면:"
    printf '    sh lifecycle/import.sh "%s"\n' "$OUTPUT_PATH"
fi

exit 0
