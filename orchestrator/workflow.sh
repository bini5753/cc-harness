#!/bin/sh
# orchestrator/workflow.sh — Harness workflow orchestrator
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh orchestrator/workflow.sh <subcommand> <project_dir> [options]
#
# Subcommands:
#   init-flow    <project_dir> "<description>"  — Full initialization workflow (8 steps)
#   audit-flow   <project_dir>                  — Audit workflow (6 steps)
#   session-start <project_dir>                 — SessionStart hook workflow
#   session-stop  <project_dir>                 — Stop hook workflow
#   status        <project_dir>                 — Overall harness health status
#
# Options:
#   --json                 Output JSON where applicable
#   --dry-run              (init-flow only) Show steps without executing
#   --project-id <id>      Override project ID
#
# Exit codes:
#   0 = all steps succeeded
#   1 = one or more steps failed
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
DESCRIPTION=""
JSON_OUTPUT=0
DRY_RUN=0
PROJECT_ID=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            project-id) PROJECT_ID="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)        JSON_OUTPUT=1 ;;
        --dry-run)     DRY_RUN=1 ;;
        --project-id)  _next_flag="project-id" ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            elif [ -z "$DESCRIPTION" ]; then
                DESCRIPTION="$_arg"
            fi
            ;;
    esac
done

if [ -z "$SUBCOMMAND" ]; then
    cat >&2 <<'EOF'
사용법: sh orchestrator/workflow.sh <subcommand> <project_dir> [options]

서브커맨드:
  init-flow    <project_dir> "<description>"  — 전체 초기화 워크플로
  audit-flow   <project_dir>                  — 감사 워크플로
  session-start <project_dir>                 — 세션 시작 훅 워크플로
  session-stop  <project_dir>                 — 세션 종료 훅 워크플로
  status        <project_dir>                 — 전체 하네스 상태

옵션:
  --json                 JSON 출력
  --dry-run              (init-flow만) 실행 없이 단계 표시
  --project-id <id>      프로젝트 ID 지정
EOF
    exit 2
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# _elapsed: compute elapsed seconds from a start timestamp (seconds since epoch)
# Usage: _elapsed "$START_TS"
_elapsed() {
    _now=$(date +%s 2>/dev/null || echo "0")
    _start="${1:-$_now}"
    echo $((_now - _start))
}

# _step_header: print "단계 N/T: <label>..."
# Usage: _step_header <n> <total> "<label>"
_step_header() {
    printf "  단계 %s/%s: %s... " "$1" "$2" "$3"
}

# _step_done: print "완료 (Xs)"
_step_done() {
    echo "완료 (${1}초)"
}

# _step_skip: print "(dry-run 스킵)"
_step_skip() {
    echo "(dry-run 스킵)"
}

# _step_fail: print "실패 (error: <msg>)"
_step_fail() {
    echo "실패 (오류: $1)"
}

# _run_step: execute a step, recording result
# Usage: _run_step <n> <total> "<label>" <command...>
# Sets: STEP_RESULT=0|1, increments STEP_FAILS on failure
_run_step() {
    _sn="$1"; _st="$2"; _slabel="$3"
    shift 3
    _s_start=$(date +%s 2>/dev/null || echo "0")

    _step_header "$_sn" "$_st" "$_slabel"

    if [ "$DRY_RUN" -eq 1 ]; then
        _step_skip
        STEP_RESULT=0
        return 0
    fi

    # Capture both stdout and stderr; suppress output unless verbose
    if "$@" >/tmp/wf_step_out_$$ 2>/tmp/wf_step_err_$$; then
        _s_elapsed=$(( $(date +%s 2>/dev/null || echo "0") - _s_start ))
        _step_done "$_s_elapsed"
        STEP_RESULT=0
    else
        _s_elapsed=$(( $(date +%s 2>/dev/null || echo "0") - _s_start ))
        _errmsg=$(head -1 /tmp/wf_step_err_$$ 2>/dev/null | head -c 80 || true)
        [ -z "$_errmsg" ] && _errmsg=$(head -1 /tmp/wf_step_out_$$ 2>/dev/null | head -c 80 || true)
        _step_fail "${_errmsg:-알 수 없는 오류}"
        STEP_RESULT=1
        STEP_FAILS=$((STEP_FAILS + 1))
        # Append error detail to error log
        printf "[단계 %s] %s\n" "$_sn" "${_errmsg:-오류}" >> /tmp/wf_errors_$$
    fi
    rm -f /tmp/wf_step_out_$$ /tmp/wf_step_err_$$
    return 0   # Always continue; error is recorded in STEP_RESULT
}

# _assert_proj_dir: validate and canonicalize PROJ_DIR
_assert_proj_dir() {
    if [ -z "$PROJ_DIR" ]; then
        echo "오류: project_dir 인수가 필요합니다." >&2
        exit 2
    fi
    if [ ! -d "$PROJ_DIR" ]; then
        echo "오류: 디렉토리가 존재하지 않습니다: $PROJ_DIR" >&2
        exit 1
    fi
    PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"
}

# _derive_project_id: extract or generate project ID
_derive_project_id() {
    if [ -n "$PROJECT_ID" ]; then
        echo "$PROJECT_ID"
        return
    fi
    # Use directory basename as project ID (sanitized)
    basename "$PROJ_DIR" | tr ' /' '__' | tr -cd 'A-Za-z0-9_-'
}

# _json_kv: build a simple JSON object from key=value pairs for output
# Usage: _json_kv key1 val1 key2 val2 ...
_json_kv() {
    printf '{'
    _first=1
    while [ "$#" -ge 2 ]; do
        _k="$1"; _v="$2"; shift 2
        [ "$_first" -eq 0 ] && printf ','
        printf '"%s":"%s"' "$_k" "$_v"
        _first=0
    done
    printf '}'
}

# ---------------------------------------------------------------------------
# Subcommand: init-flow
# ---------------------------------------------------------------------------

cmd_init_flow() {
    _assert_proj_dir
    _pid=$(_derive_project_id)
    TOTAL_STEPS=8
    STEP_FAILS=0
    > /tmp/wf_errors_$$

    echo "=== 하네스 초기화 워크플로 ==="
    echo "  프로젝트: $PROJ_DIR"
    echo "  설명: ${DESCRIPTION:-(없음)}"
    [ "$DRY_RUN" -eq 1 ] && echo "  [dry-run 모드 — 실제 실행 없음]"
    echo ""

    _flow_start=$(date +%s 2>/dev/null || echo "0")

    # Step 1: Profile project
    _run_step 1 "$TOTAL_STEPS" "프로파일링" \
        sh "$PROJECT_ROOT/core/profiler.sh" "${DESCRIPTION:-}" "$PROJ_DIR"

    # Step 2: Run bootstrapper generators (list .md prompts)
    _bdir="$PROJECT_ROOT/bootstrapper"
    _bfiles=""
    for _f in "$_bdir"/*.md; do
        [ -f "$_f" ] && _bfiles="$_bfiles $_f"
    done
    _bcount=0
    for _f in $_bfiles; do _bcount=$((_bcount + 1)); done
    _step_header "2" "$TOTAL_STEPS" "부트스트래퍼 생성기 확인 (${_bcount}개)"
    if [ "$DRY_RUN" -eq 1 ]; then
        _step_skip
    else
        if [ "$_bcount" -gt 0 ]; then
            echo "준비 완료 (${_bcount}개 생성기 확인됨)"
        else
            echo "경고: 부트스트래퍼 없음"
        fi
    fi

    # Step 3: Preflight check
    _run_step 3 "$TOTAL_STEPS" "프리플라이트 체크" \
        sh "$PROJECT_ROOT/checker/preflight.sh" "$PROJ_DIR" --no-snapshot

    # Step 4: Auto-fix issues
    _run_step 4 "$TOTAL_STEPS" "자동 수정" \
        sh "$PROJECT_ROOT/checker/auto-fix.sh" "$PROJ_DIR"

    # Step 5: Context budget analysis
    _run_step 5 "$TOTAL_STEPS" "컨텍스트 예산 분석" \
        sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$PROJ_DIR" \
            --project-id "$_pid"

    # Step 6: Create session bridge
    _run_step 6 "$TOTAL_STEPS" "세션 브릿지 생성" \
        sh "$PROJECT_ROOT/context/session-bridge.sh" create-progress "$PROJ_DIR"

    # Step 7: Generate compact hook
    _run_step 7 "$TOTAL_STEPS" "컴팩트 훅 생성" \
        sh "$PROJECT_ROOT/context/compact-manager.sh" generate-reinject "$PROJ_DIR"

    # Step 8: Summary
    _flow_elapsed=$(( $(date +%s 2>/dev/null || echo "0") - _flow_start ))
    _step_header "8" "$TOTAL_STEPS" "요약 출력"
    if [ "$DRY_RUN" -eq 1 ]; then
        _step_skip
    else
        echo "완료"
    fi

    echo ""
    echo "=== 초기화 결과 ==="
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "  [dry-run] ${TOTAL_STEPS}개 단계 표시 완료"
    else
        _bgen_count=$(ls "$PROJECT_ROOT/bootstrapper/"*.md 2>/dev/null | wc -l | tr -d ' ')
        echo "  생성기 수:     ${_bgen_count}개"
        echo "  소요 시간:     ${_flow_elapsed}초"
        if [ "$STEP_FAILS" -eq 0 ]; then
            echo "  상태:          모든 단계 성공 ✅"
        else
            echo "  상태:          ${STEP_FAILS}개 단계 실패 ⚠️"
            echo ""
            echo "  --- 오류 내역 ---"
            cat /tmp/wf_errors_$$ 2>/dev/null || true
        fi
        echo ""
        echo "  다음 단계:"
        echo "    • /harness audit — 감사 실행"
        echo "    • /harness context — 컨텍스트 상태 확인"
        echo "    • /harness learn — 메트릭 수집 및 학습"
    fi

    rm -f /tmp/wf_errors_$$

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _status="success"
        [ "$STEP_FAILS" -gt 0 ] && _status="partial"
        [ "$DRY_RUN" -eq 1 ] && _status="dry-run"
        printf '{"subcommand":"init-flow","project_dir":"%s","project_id":"%s","total_steps":%d,"failed_steps":%d,"elapsed_sec":%d,"status":"%s"}\n' \
            "$PROJ_DIR" "$_pid" "$TOTAL_STEPS" "$STEP_FAILS" "$_flow_elapsed" "$_status"
    fi

    [ "$STEP_FAILS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Subcommand: audit-flow
# ---------------------------------------------------------------------------

cmd_audit_flow() {
    _assert_proj_dir
    _pid=$(_derive_project_id)
    TOTAL_STEPS=6
    STEP_FAILS=0
    > /tmp/wf_errors_$$

    echo "=== 하네스 감사 워크플로 ==="
    echo "  프로젝트: $PROJ_DIR"
    echo ""

    _flow_start=$(date +%s 2>/dev/null || echo "0")

    # Step 1: Preflight check
    _run_step 1 "$TOTAL_STEPS" "프리플라이트 체크" \
        sh "$PROJECT_ROOT/checker/preflight.sh" "$PROJ_DIR" --no-snapshot

    # Step 2: Context budget analysis
    _run_step 2 "$TOTAL_STEPS" "컨텍스트 예산 분석" \
        sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$PROJ_DIR" \
            --project-id "$_pid"

    # Step 3: Compaction status
    _run_step 3 "$TOTAL_STEPS" "컴팩션 상태 확인" \
        sh "$PROJECT_ROOT/context/compact-manager.sh" compact-status "$PROJ_DIR"

    # Step 4: Session bridge status
    _run_step 4 "$TOTAL_STEPS" "세션 브릿지 상태 확인" \
        sh "$PROJECT_ROOT/context/session-bridge.sh" status "$PROJ_DIR"

    # Step 5: Gap analysis summary (collect-metrics as proxy)
    _run_step 5 "$TOTAL_STEPS" "갭 분석 요약 생성" \
        sh "$PROJECT_ROOT/learner/collect-metrics.sh" "$_pid"

    # Step 6: Audit report
    _flow_elapsed=$(( $(date +%s 2>/dev/null || echo "0") - _flow_start ))
    _step_header "6" "$TOTAL_STEPS" "감사 보고서 출력"
    echo "완료"

    echo ""
    echo "=== 감사 보고서 ==="
    echo "  프로젝트 ID:   $_pid"
    echo "  소요 시간:     ${_flow_elapsed}초"
    if [ "$STEP_FAILS" -eq 0 ]; then
        echo "  결과:          이상 없음 ✅"
    else
        echo "  결과:          ${STEP_FAILS}개 항목 요주의 ⚠️"
        echo ""
        echo "  --- 상세 오류 ---"
        cat /tmp/wf_errors_$$ 2>/dev/null || true
    fi

    rm -f /tmp/wf_errors_$$

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _status="clean"
        [ "$STEP_FAILS" -gt 0 ] && _status="issues"
        printf '{"subcommand":"audit-flow","project_dir":"%s","project_id":"%s","total_steps":%d,"failed_steps":%d,"elapsed_sec":%d,"status":"%s"}\n' \
            "$PROJ_DIR" "$_pid" "$TOTAL_STEPS" "$STEP_FAILS" "$_flow_elapsed" "$_status"
    fi

    [ "$STEP_FAILS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Subcommand: session-start
# ---------------------------------------------------------------------------

cmd_session_start() {
    _assert_proj_dir
    _pid=$(_derive_project_id)

    # Step 1: Load session bridge
    _bridge_out=""
    if _bridge_out=$(sh "$PROJECT_ROOT/context/session-bridge.sh" load-session "$PROJ_DIR" 2>/dev/null); then
        _bridge_ok=1
    else
        _bridge_ok=0
    fi

    # Step 2: Quick context budget check
    _budget_out=""
    if _budget_out=$(sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$PROJ_DIR" \
            --project-id "$_pid" 2>/dev/null); then
        _budget_ok=1
    else
        _budget_ok=0
    fi

    # Step 3: Compact recommendation
    _compact_rec=""
    if _compact_rec=$(sh "$PROJECT_ROOT/context/compact-manager.sh" recommend "$PROJ_DIR" 2>/dev/null); then
        _compact_ok=1
    else
        _compact_ok=0
    fi

    # Output compact summary for hook stdout
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"subcommand":"session-start","project_id":"%s","session_bridge":%s,"budget_ok":%s,"compact_recommendation":"%s"}\n' \
            "$_pid" \
            "$([ "$_bridge_ok" -eq 1 ] && echo 'true' || echo 'false')" \
            "$([ "$_budget_ok" -eq 1 ] && echo 'true' || echo 'false')" \
            "$([ "$_compact_ok" -eq 1 ] && echo 'true' || echo 'false')"
    else
        echo "=== 세션 시작 요약 ==="
        echo "  프로젝트: $PROJ_DIR"
        if [ "$_bridge_ok" -eq 1 ]; then
            echo "  세션 브릿지: 로드됨 ✅"
        else
            echo "  세션 브릿지: 없음 또는 오류 ⚠️"
        fi
        if [ "$_budget_ok" -eq 1 ]; then
            echo "  컨텍스트 예산: 확인됨 ✅"
        else
            echo "  컨텍스트 예산: 분석 실패 ⚠️"
        fi
        if [ "$_compact_ok" -eq 1 ]; then
            echo "  컴팩션 권고: 확인됨 ✅"
        else
            echo "  컴팩션 권고: 확인 불가 ⚠️"
        fi
    fi
}

# ---------------------------------------------------------------------------
# Subcommand: session-stop
# ---------------------------------------------------------------------------

cmd_session_stop() {
    _assert_proj_dir
    _pid=$(_derive_project_id)
    STEP_FAILS=0
    > /tmp/wf_errors_$$

    # Step 1: Create session handoff
    _run_step 1 "4" "세션 핸드오프 생성" \
        sh "$PROJECT_ROOT/context/session-bridge.sh" create-handoff "$PROJ_DIR"

    # Step 2: Update progress
    _run_step 2 "4" "진행 상태 업데이트" \
        sh "$PROJECT_ROOT/context/session-bridge.sh" update-progress "$PROJ_DIR"

    # Step 3: Collect metrics
    _run_step 3 "4" "메트릭 수집" \
        sh "$PROJECT_ROOT/learner/collect-metrics.sh" "$_pid"

    # Step 4: Compact state save
    _run_step 4 "4" "컴팩트 상태 저장" \
        sh "$PROJECT_ROOT/context/compact-manager.sh" pre-compact "$PROJ_DIR"

    rm -f /tmp/wf_errors_$$

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _status="ok"
        [ "$STEP_FAILS" -gt 0 ] && _status="partial"
        printf '{"subcommand":"session-stop","project_id":"%s","failed_steps":%d,"status":"%s"}\n' \
            "$_pid" "$STEP_FAILS" "$_status"
    fi

    [ "$STEP_FAILS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------

cmd_status() {
    _assert_proj_dir
    _pid=$(_derive_project_id)

    # Collect each layer status; capture exit codes without aborting
    set +e

    # Preflight
    _pf_out=$(sh "$PROJECT_ROOT/checker/preflight.sh" "$PROJ_DIR" --json --no-snapshot 2>/dev/null)
    _pf_exit=$?
    _pf_pass=$(echo "$_pf_out" | jq -r '.summary.pass // 0' 2>/dev/null || echo "?")
    _pf_fail=$(echo "$_pf_out" | jq -r '.summary.fail // 0' 2>/dev/null || echo "?")
    if [ "$_pf_exit" -eq 0 ]; then _pf_icon="✅"; elif [ "$_pf_fail" != "0" ] && [ "$_pf_fail" != "?" ]; then _pf_icon="❌"; else _pf_icon="⚠️"; fi

    # Context budget
    _ctx_out=$(sh "$PROJECT_ROOT/context/budget-analyzer.sh" "$PROJ_DIR" --project-id "$_pid" --json 2>/dev/null)
    _ctx_exit=$?
    _ctx_status=$(echo "$_ctx_out" | jq -r '.status // "unknown"' 2>/dev/null || echo "unknown")
    if [ "$_ctx_exit" -eq 0 ]; then _ctx_icon="✅"; else _ctx_icon="⚠️"; fi

    # Compaction
    _cmp_out=$(sh "$PROJECT_ROOT/context/compact-manager.sh" compact-status "$PROJ_DIR" --json 2>/dev/null)
    _cmp_exit=$?
    _cmp_health=$(echo "$_cmp_out" | jq -r '.health // "unknown"' 2>/dev/null || echo "unknown")
    if [ "$_cmp_exit" -eq 0 ]; then _cmp_icon="✅"; else _cmp_icon="⚠️"; fi

    # Session bridge
    _sb_out=$(sh "$PROJECT_ROOT/context/session-bridge.sh" status "$PROJ_DIR" --json 2>/dev/null)
    _sb_exit=$?
    _sb_exists=$(echo "$_sb_out" | jq -r '.exists // "false"' 2>/dev/null || echo "false")
    if [ "$_sb_exit" -eq 0 ] && [ "$_sb_exists" = "true" ]; then _sb_icon="✅"; elif [ "$_sb_exit" -eq 0 ]; then _sb_icon="⚠️"; else _sb_icon="❌"; fi

    # Learner last analysis
    _learn_dir="$HARNESS_REGISTRY_DIR/metrics/$_pid"
    _learn_last="없음"
    if [ -d "$_learn_dir" ]; then
        _learn_last=$(ls "$_learn_dir" 2>/dev/null | sort | tail -1 | sed 's/\.jsonl$//' || echo "없음")
    fi
    if [ "$_learn_last" != "없음" ]; then _learn_icon="✅"; else _learn_icon="⚠️"; fi

    set -e

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"subcommand":"status","project_dir":"%s","project_id":"%s","layers":{"preflight":{"pass":%s,"fail":%s,"icon":"%s"},"context":{"status":"%s","icon":"%s"},"compaction":{"health":"%s","icon":"%s"},"session_bridge":{"exists":%s,"icon":"%s"},"learner":{"last_analysis":"%s","icon":"%s"}}}\n' \
            "$PROJ_DIR" "$_pid" \
            "${_pf_pass:-0}" "${_pf_fail:-0}" "$_pf_icon" \
            "$_ctx_status" "$_ctx_icon" \
            "$_cmp_health" "$_cmp_icon" \
            "$_sb_exists" "$_sb_icon" \
            "$_learn_last" "$_learn_icon"
    else
        echo "=== 하네스 상태 ==="
        echo "  프로젝트: $PROJ_DIR"
        echo "  프로젝트 ID: $_pid"
        echo ""
        echo "  레이어별 상태:"
        printf "    %s 프리플라이트   패스: %s, 실패: %s\n" "$_pf_icon" "$_pf_pass" "$_pf_fail"
        printf "    %s 컨텍스트 예산  상태: %s\n" "$_ctx_icon" "$_ctx_status"
        printf "    %s 컴팩션        상태: %s\n" "$_cmp_icon" "$_cmp_health"
        printf "    %s 세션 브릿지   존재: %s\n" "$_sb_icon" "$_sb_exists"
        printf "    %s 학습기        마지막 분석: %s\n" "$_learn_icon" "$_learn_last"
    fi
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    init-flow)     cmd_init_flow ;;
    audit-flow)    cmd_audit_flow ;;
    session-start) cmd_session_start ;;
    session-stop)  cmd_session_stop ;;
    status)        cmd_status ;;
    *)
        echo "알 수 없는 서브커맨드: $SUBCOMMAND" >&2
        echo "유효한 서브커맨드: init-flow, audit-flow, session-start, session-stop, status" >&2
        exit 2
        ;;
esac
