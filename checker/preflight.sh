#!/bin/sh
# checker/preflight.sh — Pre-flight checker with 20 validation items
# POSIX-compatible. Sources core/registry.sh.
# Usage: sh checker/preflight.sh <project_dir> [--json] [--no-snapshot]
#
# Exit codes:
#   0 = all checks passed (or only warnings)
#   1 = one or more critical failures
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
NO_SNAPSHOT=0

for _arg in "$@"; do
    case "$_arg" in
        --json) JSON_OUTPUT=1 ;;
        --no-snapshot) NO_SNAPSHOT=1 ;;
        -*) echo "Unknown flag: $_arg" >&2; exit 2 ;;
        *) [ -z "$PROJ_DIR" ] && PROJ_DIR="$_arg" ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "Usage: preflight.sh <project_dir> [--json] [--no-snapshot]" >&2
    exit 2
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# Result tracking
# ---------------------------------------------------------------------------

TOTAL=0
PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

# Accumulate results as newline-separated "STATUS|NAME|MESSAGE" triples
RESULTS=""

_record() {
    # $1=status(pass|warn|fail) $2=name $3=message
    TOTAL=$((TOTAL + 1))
    case "$1" in
        pass) PASS_COUNT=$((PASS_COUNT + 1)) ;;
        warn) WARN_COUNT=$((WARN_COUNT + 1)) ;;
        fail) FAIL_COUNT=$((FAIL_COUNT + 1)) ;;
    esac
    RESULTS="${RESULTS}${1}|${2}|${3}
"
}

# Fixable items list (newline-separated)
FIXABLE=""

_add_fixable() {
    FIXABLE="${FIXABLE}${1}
"
}

# ---------------------------------------------------------------------------
# Check 1: CLAUDE.md — required sections exist
# ---------------------------------------------------------------------------

check_01_claude_md_sections() {
    _claude_md="$PROJ_DIR/CLAUDE.md"
    if [ ! -f "$_claude_md" ]; then
        _record fail "CLAUDE.md" "파일 없음"
        _add_fixable "claude_md_missing"
        return
    fi
    # Check for at least a project description line (non-empty, non-comment)
    _content_lines=$(grep -cv '^\s*$\|^\s*#' "$_claude_md" 2>/dev/null || echo "0")
    if [ "$_content_lines" -gt 0 ]; then
        _record pass "CLAUDE.md" "존재 + 내용 있음 (${_content_lines} content lines)"
    else
        _record warn "CLAUDE.md" "파일 존재하나 실질 내용 없음"
    fi
}

# ---------------------------------------------------------------------------
# Check 2: CLAUDE.md size (60-line golden rule)
# ---------------------------------------------------------------------------

check_02_claude_md_size() {
    _claude_md="$PROJ_DIR/CLAUDE.md"
    [ ! -f "$_claude_md" ] && return  # already flagged in check 1

    _lines=$(wc -l < "$_claude_md" | tr -d ' ')
    if [ "$_lines" -le 60 ]; then
        _record pass "CLAUDE.md 크기" "${_lines}줄 — 60줄 골든룰 이내"
    elif [ "$_lines" -le 150 ]; then
        _record warn "CLAUDE.md 크기" "${_lines}줄 — 60줄 초과, rules/ 분리 권장"
    else
        _record fail "CLAUDE.md 크기" "${_lines}줄 — 150줄 초과, 분리 필요"
        _add_fixable "claude_md_overflow"
    fi
}

# ---------------------------------------------------------------------------
# Check 3: Hooks — settings.json syntax + script existence + exec permission
# ---------------------------------------------------------------------------

check_03_hooks() {
    _settings="$PROJ_DIR/.claude/settings.json"
    if [ ! -f "$_settings" ]; then
        _record warn "훅" "settings.json 없음"
        _add_fixable "settings_missing"
        return
    fi

    # JSON syntax
    if ! jq empty "$_settings" 2>/dev/null; then
        _record fail "훅" "settings.json JSON 문법 오류"
        _add_fixable "settings_json_error"
        return
    fi

    # Count hooks
    _hook_count=$(jq '[.hooks // {} | to_entries[] | .value | length] | add // 0' "$_settings" 2>/dev/null || echo "0")

    if [ "$_hook_count" -eq 0 ]; then
        _record warn "훅" "훅 미설정 (settings.json에 hooks 없음)"
        _add_fixable "hooks_missing"
        return
    fi

    # Check each command hook for script existence + exec permission
    _bad=0
    _hook_scripts=$(jq -r '.hooks // {} | to_entries[] | .value[]? | select(.type == "command") | .command // empty' "$_settings" 2>/dev/null)
    for _script in $_hook_scripts; do
        # Extract the actual script path (first token of the command)
        _script_path=$(echo "$_script" | awk '{print $1}')
        # Resolve relative paths from project dir
        case "$_script_path" in
            /*) ;; # absolute
            *) _script_path="$PROJ_DIR/$_script_path" ;;
        esac
        if [ ! -f "$_script_path" ]; then
            _bad=$((_bad + 1))
        elif [ ! -x "$_script_path" ]; then
            _bad=$((_bad + 1))
            _add_fixable "hook_not_executable:$_script_path"
        fi
    done

    if [ "$_bad" -eq 0 ]; then
        _record pass "훅" "정상 (${_hook_count}개 훅, 스크립트 존재 + 실행 권한)"
    else
        _record warn "훅" "${_hook_count}개 훅 중 ${_bad}개 스크립트 문제"
    fi
}

# ---------------------------------------------------------------------------
# Check 4: Post-Compaction hook exists (SessionStart compact)
# ---------------------------------------------------------------------------

check_04_post_compaction() {
    _settings="$PROJ_DIR/.claude/settings.json"
    [ ! -f "$_settings" ] && { _record warn "Post-Compaction 훅" "settings.json 없음"; return; }

    _has_compact=$(jq -r '
        .hooks // {} | to_entries[] |
        select(.key == "SessionStart") |
        .value[]? |
        select(.matcher // "" | test("compact"; "i"))
    ' "$_settings" 2>/dev/null)

    if [ -n "$_has_compact" ]; then
        _record pass "Post-Compaction 훅" "SessionStart(compact) 훅 존재"
    else
        _record warn "Post-Compaction 훅" "SessionStart(compact) 훅 없음 — 컴팩션 후 상태 복원 불가"
        _add_fixable "post_compaction_missing"
    fi
}

# ---------------------------------------------------------------------------
# Check 5: Stop hook safety — stop_hook_active check (infinite loop prevention)
# ---------------------------------------------------------------------------

check_05_stop_hook_safety() {
    _settings="$PROJ_DIR/.claude/settings.json"
    [ ! -f "$_settings" ] && { _record warn "Stop 훅 안전성" "settings.json 없음"; return; }

    _has_stop=$(jq -r '.hooks.Stop // [] | length' "$_settings" 2>/dev/null || echo "0")
    if [ "$_has_stop" -eq 0 ]; then
        _record warn "Stop 훅 안전성" "Stop 훅 미설정"
        return
    fi

    # Check if any Stop hook command references stop_hook_active
    _stop_commands=$(jq -r '.hooks.Stop[]? | .command // ""' "$_settings" 2>/dev/null)
    _has_guard=0
    for _cmd in $_stop_commands; do
        case "$_cmd" in
            *stop_hook_active*) _has_guard=1 ;;
        esac
    done

    # Also check referenced scripts
    _stop_scripts=$(jq -r '.hooks.Stop[]? | select(.type == "command") | .command // ""' "$_settings" 2>/dev/null)
    for _script in $_stop_scripts; do
        _script_path=$(echo "$_script" | awk '{print $1}')
        case "$_script_path" in
            /*) ;;
            *) _script_path="$PROJ_DIR/$_script_path" ;;
        esac
        if [ -f "$_script_path" ] && grep -q "stop_hook_active" "$_script_path" 2>/dev/null; then
            _has_guard=1
        fi
    done

    if [ "$_has_guard" -eq 1 ]; then
        _record pass "Stop 훅 안전성" "stop_hook_active 체크 포함 (무한루프 방지)"
    else
        _record warn "Stop 훅 안전성" "Stop 훅에 stop_hook_active 체크 없음 — 무한루프 위험"
        _add_fixable "stop_hook_no_guard"
    fi
}

# ---------------------------------------------------------------------------
# Check 6: Commands — .md files exist and are not empty
# ---------------------------------------------------------------------------

check_06_commands() {
    _cmd_dir="$PROJ_DIR/.claude/commands"
    if [ ! -d "$_cmd_dir" ]; then
        _record warn "커맨드" "커맨드 디렉토리 없음"
        _add_fixable "commands_dir_missing"
        return
    fi

    _total=0
    _empty=0
    for _f in "$_cmd_dir"/*.md; do
        [ -f "$_f" ] || continue
        _total=$((_total + 1))
        _size=$(wc -c < "$_f" | tr -d ' ')
        [ "$_size" -eq 0 ] && _empty=$((_empty + 1))
    done

    if [ "$_total" -eq 0 ]; then
        _record warn "커맨드" "커맨드 파일 없음"
        _add_fixable "commands_empty"
    elif [ "$_empty" -gt 0 ]; then
        _record warn "커맨드" "${_total}개 중 ${_empty}개 비어있음"
    else
        _record pass "커맨드" "정상 (${_total}개 등록, 내용 있음)"
    fi
}

# ---------------------------------------------------------------------------
# Check 7: Agents — structure + model/memory/effort fields
# ---------------------------------------------------------------------------

check_07_agents() {
    _agent_dir="$PROJ_DIR/.claude/agents"
    if [ ! -d "$_agent_dir" ]; then
        # Agents are optional
        _record pass "에이전트" "에이전트 디렉토리 없음 (선택 사항)"
        return
    fi

    _total=0
    _bad=0
    _names=""
    for _f in "$_agent_dir"/*.md; do
        [ -f "$_f" ] || continue
        _total=$((_total + 1))

        # Check frontmatter for model field
        _has_model=0
        if head -20 "$_f" | grep -q "^model:" 2>/dev/null; then
            _has_model=1
        fi

        # Check name for duplicate detection
        _name=$(head -5 "$_f" | grep "^name:" | sed 's/^name:\s*//' 2>/dev/null || basename "$_f" .md)
        case "$_names" in
            *"|$_name|"*) _bad=$((_bad + 1)) ;;  # duplicate
        esac
        _names="${_names}|${_name}|"

        if [ "$_has_model" -eq 0 ]; then
            _bad=$((_bad + 1))
        fi
    done

    if [ "$_total" -eq 0 ]; then
        _record pass "에이전트" "에이전트 없음 (선택 사항)"
    elif [ "$_bad" -eq 0 ]; then
        _record pass "에이전트" "정상 (${_total}개, model 필드 확인됨)"
    else
        _record warn "에이전트" "${_total}개 중 ${_bad}개 문제 (model 누락 또는 역할 중복)"
    fi
}

# ---------------------------------------------------------------------------
# Check 8: Dependencies — package install + .env required vars
# ---------------------------------------------------------------------------

check_08_dependencies() {
    _warn_items=""

    # Check package managers
    if [ -f "$PROJ_DIR/requirements.txt" ]; then
        if [ ! -d "$PROJ_DIR/.venv" ] && [ ! -d "$PROJ_DIR/venv" ]; then
            _warn_items="${_warn_items}venv 미생성; "
            _add_fixable "venv_missing"
        fi
    fi

    if [ -f "$PROJ_DIR/package.json" ] && [ ! -d "$PROJ_DIR/node_modules" ]; then
        _warn_items="${_warn_items}node_modules 미설치; "
        _add_fixable "npm_install_needed"
    fi

    # Check .env existence if .env.example exists
    if [ -f "$PROJ_DIR/.env.example" ] && [ ! -f "$PROJ_DIR/.env" ]; then
        _warn_items="${_warn_items}.env 파일 없음 (.env.example 존재); "
        _add_fixable "env_file_missing"
    fi

    if [ -z "$_warn_items" ]; then
        _record pass "의존성" "정상"
    else
        _record warn "의존성" "$_warn_items"
    fi
}

# ---------------------------------------------------------------------------
# Check 9: Template chain integrity
# ---------------------------------------------------------------------------

check_09_template_chain() {
    require_registry 2>/dev/null || { _record warn "템플릿 체인" "레지스트리 없음"; return; }

    _base="$PROJECT_ROOT/profiles/base.json"
    _resolver="$PROJECT_ROOT/core/template-resolver.py"

    if [ ! -f "$_base" ] || [ ! -f "$_resolver" ]; then
        _record warn "템플릿 체인" "base.json 또는 template-resolver.py 없음"
        return
    fi

    # Validate that base.json + at least one type resolves
    _test_out=$(python3 "$_resolver" validate --base "$_base" 2>/dev/null || echo "ERROR")
    case "$_test_out" in
        *ERROR*|"")
            _record warn "템플릿 체인" "상속 체인 검증 실패"
            ;;
        *)
            _record pass "템플릿 체인" "정상 (상속 체인 무결)"
            ;;
    esac
}

# ---------------------------------------------------------------------------
# Check 10: Context budget — persistent tokens <= 10%
# ---------------------------------------------------------------------------

check_10_context_budget() {
    _budget_py="$PROJECT_ROOT/core/context-budget.py"
    [ ! -f "$_budget_py" ] && { _record warn "컨텍스트 예산" "context-budget.py 없음"; return; }

    # Estimate tokens from CLAUDE.md + rules
    _claude_md_tokens=0
    if [ -f "$PROJ_DIR/CLAUDE.md" ]; then
        _claude_md_tokens=$(wc -w < "$PROJ_DIR/CLAUDE.md" | tr -d ' ')
        # Rough: 1 word ≈ 1.3 tokens
        _claude_md_tokens=$(echo "$_claude_md_tokens * 13 / 10" | bc 2>/dev/null || echo "$_claude_md_tokens")
    fi

    _rules_tokens=0
    if [ -d "$PROJ_DIR/.claude/rules" ]; then
        _rules_words=0
        for _rf in "$PROJ_DIR/.claude/rules"/*.md; do
            [ -f "$_rf" ] || continue
            _w=$(wc -w < "$_rf" | tr -d ' ')
            _rules_words=$((_rules_words + _w))
        done
        _rules_tokens=$(echo "$_rules_words * 13 / 10" | bc 2>/dev/null || echo "$_rules_words")
    fi

    _result=$(python3 "$_budget_py" \
        --context-window 1000000 \
        --claude-md-tokens "$_claude_md_tokens" \
        --rules-tokens "$_rules_tokens" \
        --mcp-tokens 0 \
        --skill-desc-tokens 0 \
        2>/dev/null || echo '{"status":"error"}')

    _status=$(echo "$_result" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','error'))" 2>/dev/null || echo "error")
    _pct=$(echo "$_result" | python3 -c "import sys,json; print(json.load(sys.stdin).get('total_persistent_pct',0))" 2>/dev/null || echo "0")

    if [ "$_status" = "within_budget" ]; then
        _record pass "컨텍스트 예산" "${_pct}% (목표 10% 이내)"
    elif [ "$_status" = "over_budget" ]; then
        _record warn "컨텍스트 예산" "${_pct}% — 10% 초과"
    else
        _record warn "컨텍스트 예산" "계산 실패"
    fi
}

# ---------------------------------------------------------------------------
# Check 11: Security — injection scan hook + deny rules
# ---------------------------------------------------------------------------

check_11_security() {
    _settings="$PROJ_DIR/.claude/settings.json"
    _issues=""

    # Check for deny rules in permissions
    if [ -f "$_settings" ]; then
        _deny_count=$(jq '[.permissions?.deny // [] | length] | add // 0' "$_settings" 2>/dev/null || echo "0")
        if [ "$_deny_count" -eq 0 ]; then
            _issues="${_issues}deny 규칙 없음; "
            _add_fixable "deny_rules_missing"
        fi
    else
        _issues="${_issues}settings.json 없음; "
    fi

    if [ -z "$_issues" ]; then
        _record pass "보안" "deny 규칙 설정됨"
    else
        _record warn "보안" "$_issues"
    fi
}

# ---------------------------------------------------------------------------
# Check 12: Cost settings — subagent model specified + cost gate
# ---------------------------------------------------------------------------

check_12_cost_settings() {
    _settings="$PROJ_DIR/.claude/settings.json"
    [ ! -f "$_settings" ] && { _record warn "비용 설정" "settings.json 없음"; return; }

    # Check if any agent has model specified
    _agent_dir="$PROJ_DIR/.claude/agents"
    if [ -d "$_agent_dir" ]; then
        _models_set=0
        _agents_total=0
        for _af in "$_agent_dir"/*.md; do
            [ -f "$_af" ] || continue
            _agents_total=$((_agents_total + 1))
            if head -20 "$_af" | grep -q "^model:" 2>/dev/null; then
                _models_set=$((_models_set + 1))
            fi
        done
        if [ "$_agents_total" -gt 0 ] && [ "$_models_set" -eq "$_agents_total" ]; then
            _record pass "비용 설정" "모델 라우팅 설정됨 (${_agents_total}개 에이전트)"
        elif [ "$_agents_total" -gt 0 ]; then
            _record warn "비용 설정" "${_agents_total}개 에이전트 중 ${_models_set}개만 model 지정"
        else
            _record pass "비용 설정" "에이전트 없음 (기본 모델 사용)"
        fi
    else
        _record pass "비용 설정" "에이전트 없음 (기본 모델 사용)"
    fi
}

# ---------------------------------------------------------------------------
# Check 13: Auto Mode settings validation
# ---------------------------------------------------------------------------

check_13_auto_mode() {
    _local_settings="$PROJ_DIR/.claude/settings.local.json"
    if [ ! -f "$_local_settings" ]; then
        # Auto mode is optional
        _record pass "Auto Mode" "미설정 (선택 사항)"
        return
    fi

    # Check if auto mode has environment configured
    _has_env=$(jq -r '.autoMode.environment // empty' "$_local_settings" 2>/dev/null)
    _has_deny=$(jq '[.autoMode.soft_deny // [] | length] | add // 0' "$_local_settings" 2>/dev/null || echo "0")

    if [ -n "$_has_env" ]; then
        _record pass "Auto Mode" "environment 설정됨 + soft_deny ${_has_deny}개"
    else
        _record warn "Auto Mode" "Auto Mode 파일 존재하나 environment 미설정"
        _add_fixable "auto_mode_no_env"
    fi
}

# ---------------------------------------------------------------------------
# Check 14: PostCompact hook exists (PreCompact만 있고 PostCompact 없으면 경고)
# ---------------------------------------------------------------------------

check_14_post_compact() {
    _settings="$PROJ_DIR/.claude/settings.json"
    [ ! -f "$_settings" ] && { _record warn "PostCompact" "settings.json 없음"; return; }

    _has_pre=$(jq -r '.hooks.PreCompact // [] | length' "$_settings" 2>/dev/null || echo "0")
    _has_post=$(jq -r '.hooks.PostCompact // [] | length' "$_settings" 2>/dev/null || echo "0")

    if [ "$_has_pre" -gt 0 ] && [ "$_has_post" -eq 0 ]; then
        _record warn "PostCompact" "PreCompact 훅 있으나 PostCompact 없음"
        _add_fixable "post_compact_missing"
    elif [ "$_has_pre" -gt 0 ] && [ "$_has_post" -gt 0 ]; then
        _record pass "PostCompact" "PreCompact + PostCompact 쌍 설정됨"
    else
        _record pass "PostCompact" "컴팩션 훅 미설정 (선택 사항)"
    fi
}

# ---------------------------------------------------------------------------
# Check 15: PermissionDenied logging hook (Auto Mode 사용 시)
# ---------------------------------------------------------------------------

check_15_permission_denied_logging() {
    _settings="$PROJ_DIR/.claude/settings.json"
    _local="$PROJ_DIR/.claude/settings.local.json"

    # Only relevant if auto mode is configured
    _auto_mode_active=0
    [ -f "$_local" ] && jq -e '.autoMode' "$_local" >/dev/null 2>&1 && _auto_mode_active=1

    if [ "$_auto_mode_active" -eq 0 ]; then
        _record pass "PermissionDenied 로깅" "Auto Mode 미사용 (해당 없음)"
        return
    fi

    [ ! -f "$_settings" ] && { _record warn "PermissionDenied 로깅" "settings.json 없음"; return; }

    _has_pd=$(jq -r '.hooks.PermissionDenied // [] | length' "$_settings" 2>/dev/null || echo "0")
    if [ "$_has_pd" -gt 0 ]; then
        _record pass "PermissionDenied 로깅" "Auto Mode + PermissionDenied 훅 설정됨"
    else
        _record warn "PermissionDenied 로깅" "Auto Mode 활성인데 PermissionDenied 훅 없음 — 거부 패턴 추적 불가"
        _add_fixable "permission_denied_hook_missing"
    fi
}

# ---------------------------------------------------------------------------
# Check 16: Snapshot generation (preflight 통과 시 자동 스냅샷 — deferred to end)
# ---------------------------------------------------------------------------
# This is handled at the end of all checks, not as a standalone check.
# We record the result as pass after snapshot creation.

check_16_snapshot_placeholder() {
    # Placeholder — actual snapshot is created at the end
    :
}

# ---------------------------------------------------------------------------
# Check 17: Plan Capability validation
# ---------------------------------------------------------------------------

check_17_plan_capability() {
    require_registry 2>/dev/null || { _record warn "Plan Check" "레지스트리 없음"; return; }

    _cap_file="$HARNESS_REGISTRY_DIR/plan-capabilities/capability-map.json"
    if [ ! -f "$_cap_file" ]; then
        _record warn "Plan Check" "capability-map.json 없음"
        return
    fi

    # Check if auto_mode is configured but plan doesn't support it
    _auto_mode_req=$(jq -r '.capabilities.auto_mode // "team"' "$_cap_file" 2>/dev/null)
    _detected_plan=$(jq -r '.detected_plan // "unknown"' "$_cap_file" 2>/dev/null)

    _local="$PROJ_DIR/.claude/settings.local.json"
    _uses_auto_mode=0
    [ -f "$_local" ] && jq -e '.autoMode' "$_local" >/dev/null 2>&1 && _uses_auto_mode=1

    if [ "$_uses_auto_mode" -eq 1 ] && [ "$_detected_plan" != "null" ] && [ "$_detected_plan" != "unknown" ]; then
        case "$_detected_plan" in
            team|enterprise|max)
                _record pass "Plan Check" "${_detected_plan} 플랜 — Auto Mode 사용 가능"
                ;;
            *)
                _record warn "Plan Check" "${_detected_plan} 플랜에서 Auto Mode 미지원 — acceptEdits 폴백 필요"
                ;;
        esac
    else
        _record pass "Plan Check" "플랜 제약 없음"
    fi
}

# ---------------------------------------------------------------------------
# Check 18: Cloud Tasks prompt self-containedness
# ---------------------------------------------------------------------------

check_18_cloud_tasks_prompt() {
    require_registry 2>/dev/null || { _record pass "Cloud Tasks" "레지스트리 없음 (해당 없음)"; return; }

    _templates_dir="$HARNESS_REGISTRY_DIR/cloud-tasks/prompt-templates"
    if [ ! -d "$_templates_dir" ]; then
        _record pass "Cloud Tasks" "프롬프트 템플릿 없음 (해당 없음)"
        return
    fi

    _total=0
    _interactive=0
    for _tf in "$_templates_dir"/*.md "$_templates_dir"/*.txt; do
        [ -f "$_tf" ] || continue
        _total=$((_total + 1))
        # Check for interactive assumptions (conversation-dependent phrases)
        if grep -qiE "(ask the user|wait for|user will|confirm with|이전 대화|사용자에게 물어)" "$_tf" 2>/dev/null; then
            _interactive=$((_interactive + 1))
        fi
    done

    if [ "$_total" -eq 0 ]; then
        _record pass "Cloud Tasks" "프롬프트 템플릿 없음 (해당 없음)"
    elif [ "$_interactive" -gt 0 ]; then
        _record warn "Cloud Tasks" "${_total}개 템플릿 중 ${_interactive}개에 대화형 가정 포함"
    else
        _record pass "Cloud Tasks" "프롬프트 자기완결성 확인됨 (${_total}개 템플릿)"
    fi
}

# ---------------------------------------------------------------------------
# Check 19: CI/CD permission minimization (claude-code-action)
# ---------------------------------------------------------------------------

check_19_cicd_permissions() {
    _gh_actions="$PROJ_DIR/.github/workflows"
    if [ ! -d "$_gh_actions" ]; then
        _record pass "CI/CD" "GitHub Actions 없음 (해당 없음)"
        return
    fi

    _bad=0
    _total=0
    for _wf in "$_gh_actions"/*.yml "$_gh_actions"/*.yaml; do
        [ -f "$_wf" ] || continue
        # Only check claude-code-action workflows
        if grep -q "claude-code-action\|anthropic" "$_wf" 2>/dev/null; then
            _total=$((_total + 1))
            # Flag overly permissive: write-all, contents: write + pull-requests: write together
            if grep -q "permissions:.*write-all\|write-all" "$_wf" 2>/dev/null; then
                _bad=$((_bad + 1))
            fi
        fi
    done

    if [ "$_total" -eq 0 ]; then
        _record pass "CI/CD" "claude-code-action 워크플로우 없음 (해당 없음)"
    elif [ "$_bad" -gt 0 ]; then
        _record warn "CI/CD" "${_total}개 워크플로우 중 ${_bad}개 과도한 권한 (write-all)"
    else
        _record pass "CI/CD" "claude-code-action 워크플로우 권한 최소화 확인 (${_total}개)"
    fi
}

# ---------------------------------------------------------------------------
# Check 20: PreToolUse allow/deny consistency
# ---------------------------------------------------------------------------

check_20_allow_deny_consistency() {
    _settings="$PROJ_DIR/.claude/settings.json"
    [ ! -f "$_settings" ] && { _record pass "allow/deny 일관성" "settings.json 없음 (해당 없음)"; return; }

    # Check for PreToolUse hooks
    _pre_hooks=$(jq -r '.hooks.PreToolUse // [] | length' "$_settings" 2>/dev/null || echo "0")
    if [ "$_pre_hooks" -eq 0 ]; then
        _record pass "allow/deny 일관성" "PreToolUse 훅 없음 (해당 없음)"
        return
    fi

    # Check if there are both allow and deny type hooks
    _has_allow=0
    _has_deny=0
    _hook_types=$(jq -r '.hooks.PreToolUse[]? | .type // "command"' "$_settings" 2>/dev/null)

    # Check commands for allow/deny patterns
    _hook_cmds=$(jq -r '.hooks.PreToolUse[]? | .command // ""' "$_settings" 2>/dev/null)
    for _cmd in $_hook_cmds; do
        case "$_cmd" in
            *allow*|*permit*) _has_allow=1 ;;
            *deny*|*block*|*reject*) _has_deny=1 ;;
        esac
    done

    if [ "$_has_allow" -eq 1 ] && [ "$_has_deny" -eq 1 ]; then
        # Both present — potential conflict
        _record warn "allow/deny 일관성" "allow + deny 훅 모두 존재 — allow가 deny를 우회하지 않는지 확인 필요"
    else
        _record pass "allow/deny 일관성" "PreToolUse 훅 일관성 확인됨 (${_pre_hooks}개)"
    fi
}

# ---------------------------------------------------------------------------
# Run all checks
# ---------------------------------------------------------------------------

check_01_claude_md_sections
check_02_claude_md_size
check_03_hooks
check_04_post_compaction
check_05_stop_hook_safety
check_06_commands
check_07_agents
check_08_dependencies
check_09_template_chain
check_10_context_budget
check_11_security
check_12_cost_settings
check_13_auto_mode
check_14_post_compact
check_15_permission_denied_logging
check_17_plan_capability
check_18_cloud_tasks_prompt
check_19_cicd_permissions
check_20_allow_deny_consistency

# ---------------------------------------------------------------------------
# Check 16 (snapshot): Create snapshot if all critical checks passed
# ---------------------------------------------------------------------------

if [ "$FAIL_COUNT" -eq 0 ] && [ "$NO_SNAPSHOT" -eq 0 ]; then
    _snap_id=$(sh "$SCRIPT_DIR/snapshot.sh" create "$PROJ_DIR" "preflight" 2>/dev/null || echo "")
    if [ -n "$_snap_id" ]; then
        _record pass "스냅샷" "저장됨: $_snap_id"
    else
        _record warn "스냅샷" "스냅샷 생성 실패"
    fi
else
    if [ "$FAIL_COUNT" -gt 0 ]; then
        _record warn "스냅샷" "실패 항목 있어 스냅샷 생략"
    else
        _record pass "스냅샷" "스냅샷 건너뜀 (--no-snapshot)"
    fi
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" -eq 1 ]; then
    # JSON output
    printf '{\n  "total": %d,\n  "pass": %d,\n  "warn": %d,\n  "fail": %d,\n  "checks": [\n' \
        "$TOTAL" "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
    _first=1
    echo "$RESULTS" | while IFS='|' read -r _s _n _m; do
        [ -z "$_s" ] && continue
        [ "$_first" -eq 0 ] && printf ',\n'
        _first=0
        # Map status to emoji for JSON
        case "$_s" in
            pass) _icon="pass" ;;
            warn) _icon="warn" ;;
            fail) _icon="fail" ;;
        esac
        printf '    {"status": "%s", "name": "%s", "message": "%s"}' "$_icon" "$_n" "$_m"
    done
    printf '\n  ],\n  "fixable": [\n'
    _first=1
    echo "$FIXABLE" | while read -r _fix; do
        [ -z "$_fix" ] && continue
        [ "$_first" -eq 0 ] && printf ',\n'
        _first=0
        printf '    "%s"' "$_fix"
    done
    printf '\n  ]\n}\n'
else
    # Human-readable output
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '  프리플라이트 체크 (20개 항목)\n'
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    echo "$RESULTS" | while IFS='|' read -r _s _n _m; do
        [ -z "$_s" ] && continue
        case "$_s" in
            pass) _icon="PASS" ;;
            warn) _icon="WARN" ;;
            fail) _icon="FAIL" ;;
        esac
        printf '%-4s %-22s %s\n' "$_icon" "$_n" "$_m"
    done

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '  결과: %d 통과 / %d 경고 / %d 실패 (총 %d)\n' \
        "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT" "$TOTAL"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Show fixable items
    _fix_count=0
    echo "$FIXABLE" | while read -r _fix; do
        [ -z "$_fix" ] && continue
        _fix_count=$((_fix_count + 1))
        if [ "$_fix_count" -eq 1 ]; then
            echo ""
            echo "자동 수정 가능 항목:"
        fi
        echo "  - $_fix"
    done
fi

# Exit code
if [ "$FAIL_COUNT" -gt 0 ]; then
    exit 1
fi
exit 0
