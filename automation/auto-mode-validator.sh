#!/bin/sh
# automation/auto-mode-validator.sh — Auto Mode 설정 검증기
# POSIX-compatible. Sources core/registry.sh.
#
# .claude/settings.local.json의 autoMode 섹션을 검증한다.
# claude CLI가 있으면 'claude auto-mode critique'를 실행하고,
# 없으면 로컬 규칙으로만 검증한다.
#
# Subcommands:
#   validate <project_dir>        — Auto Mode 설정 검증
#   check-defaults <project_dir>  — 기본값 확인 (claude auto-mode defaults 래핑)
#   compare <project_dir>         — 현재 설정과 권장 설정 비교
#
# Arguments: [--json] [--project-id <id>]
#
# Exit codes:
#   0 = pass (또는 warn만 있음)
#   1 = fail (치명적 오류)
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
        --project-id)  _next_flag="project-id" ;;
        -*)
            echo "Unknown flag: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            else
                echo "Unexpected argument: $_arg" >&2
                exit 2
            fi
            ;;
    esac
done

# 사용법 출력
_print_usage() {
    cat >&2 <<'EOF'
Usage: auto-mode-validator.sh <subcommand> <project_dir> [--json] [--project-id <id>]

Subcommands:
  validate <project_dir>        Auto Mode 설정 검증
  check-defaults <project_dir>  기본값 확인
  compare <project_dir>         현재 설정과 권장 설정 비교
EOF
}

if [ -z "$SUBCOMMAND" ]; then
    _print_usage
    exit 2
fi

case "$SUBCOMMAND" in
    validate|check-defaults|compare) ;;
    *)
        echo "Unknown subcommand: $SUBCOMMAND" >&2
        _print_usage
        exit 2
        ;;
esac

if [ -z "$PROJ_DIR" ]; then
    echo "Error: project_dir is required." >&2
    _print_usage
    exit 2
fi

# project_dir 절대 경로 확인
if [ ! -d "$PROJ_DIR" ]; then
    echo "Error: project directory not found: $PROJ_DIR" >&2
    exit 1
fi
PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# settings.local.json 경로
SETTINGS_LOCAL="$PROJ_DIR/.claude/settings.local.json"

# ---------------------------------------------------------------------------
# 결과 추적
# ---------------------------------------------------------------------------

TOTAL=0
PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0
RESULTS=""   # "STATUS|NAME|MESSAGE\n" 형식으로 누적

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

# ---------------------------------------------------------------------------
# CLI 가용성 확인
# ---------------------------------------------------------------------------

CLAUDE_CLI_AVAILABLE=0
if command -v claude >/dev/null 2>&1; then
    CLAUDE_CLI_AVAILABLE=1
fi

# ---------------------------------------------------------------------------
# 로컬 검증 함수
# ---------------------------------------------------------------------------

# 설정 파일 존재 여부 확인
_check_settings_file_exists() {
    if [ ! -f "$SETTINGS_LOCAL" ]; then
        _record warn "settings.local.json" ".claude/settings.local.json 파일 없음 — auto-mode-generator.py로 생성 권장"
        return 1
    fi
    _record pass "settings.local.json" "파일 존재: $SETTINGS_LOCAL"
    return 0
}

# JSON 문법 확인
_check_json_syntax() {
    if ! jq empty "$SETTINGS_LOCAL" 2>/dev/null; then
        _record fail "JSON 문법" "settings.local.json JSON 파싱 오류"
        return 1
    fi
    _record pass "JSON 문법" "유효한 JSON"
    return 0
}

# autoMode 섹션 존재 확인
_check_auto_mode_section() {
    _has_am="$(jq 'has("autoMode")' "$SETTINGS_LOCAL" 2>/dev/null || echo "false")"
    if [ "$_has_am" != "true" ]; then
        _record fail "autoMode 섹션" "autoMode 키 없음"
        return 1
    fi
    _record pass "autoMode 섹션" "autoMode 섹션 존재"
    return 0
}

# environment 필드 검증
_check_environment() {
    _env="$(jq -r '.autoMode.environment // ""' "$SETTINGS_LOCAL" 2>/dev/null)"
    if [ -z "$_env" ]; then
        _record fail "autoMode.environment" "environment가 비어 있음 — 분류기 컨텍스트 없음"
        return 1
    fi
    _env_len="${#_env}"
    if [ "$_env_len" -lt 10 ]; then
        _record warn "autoMode.environment" "environment가 너무 짧음 (${_env_len}자) — 구체적인 환경 설명 권장"
        return 0
    fi
    _record pass "autoMode.environment" "environment 설정됨 (${_env_len}자)"
    return 0
}

# allow 배열 검증
_check_allow_array() {
    _allow_type="$(jq -r '.autoMode.allow | type' "$SETTINGS_LOCAL" 2>/dev/null || echo "null")"
    if [ "$_allow_type" != "array" ]; then
        _record fail "autoMode.allow" "allow가 배열이 아님 (type: $_allow_type)"
        return 1
    fi

    _allow_count="$(jq '.autoMode.allow | length' "$SETTINGS_LOCAL" 2>/dev/null || echo "0")"
    if [ "$_allow_count" -eq 0 ]; then
        _record warn "autoMode.allow" "allow 배열이 비어 있음 — 허용 명령 없음"
        return 0
    fi

    # 과도하게 넓은 패턴 확인: "*" 단독 또는 "rm -rf" 등
    _broad="$(jq -r '.autoMode.allow[]' "$SETTINGS_LOCAL" 2>/dev/null | grep -E '^(\*|rm -rf)$' | wc -l | tr -d ' ')"
    if [ "$_broad" -gt 0 ]; then
        _record fail "autoMode.allow" "과도하게 광범위한 allow 패턴 발견 (예: \"*\", \"rm -rf\") — 보안 위험"
        return 1
    fi

    _record pass "autoMode.allow" "${_allow_count}개 항목, 광범위한 패턴 없음"
    return 0
}

# soft_deny 배열 검증
_check_soft_deny_array() {
    _sd_type="$(jq -r '.autoMode.soft_deny | type' "$SETTINGS_LOCAL" 2>/dev/null || echo "null")"
    if [ "$_sd_type" != "array" ]; then
        _record fail "autoMode.soft_deny" "soft_deny가 배열이 아님 (type: $_sd_type)"
        return 1
    fi

    _sd_count="$(jq '.autoMode.soft_deny | length' "$SETTINGS_LOCAL" 2>/dev/null || echo "0")"
    if [ "$_sd_count" -eq 0 ]; then
        _record warn "autoMode.soft_deny" "soft_deny 배열이 비어 있음 — 최소한 'git push --force' 추가 권장"
        return 0
    fi

    # 최소한 git push --force 포함 여부 확인
    _has_force_push="$(jq -r '.autoMode.soft_deny[]' "$SETTINGS_LOCAL" 2>/dev/null | grep -c 'git push --force' || true)"
    if [ "$_has_force_push" -eq 0 ]; then
        _record warn "autoMode.soft_deny" "${_sd_count}개 항목 — 'git push --force' 없음 (추가 권장)"
    else
        _record pass "autoMode.soft_deny" "${_sd_count}개 항목, 'git push --force' 포함"
    fi
    return 0
}

# allow와 soft_deny 간 중복 확인
_check_no_duplicates() {
    _dups="$(jq -r '
        .autoMode as $am |
        ($am.allow // []) as $allow |
        ($am.soft_deny // []) as $sd |
        [$allow[] | select(. as $a | $sd | index($a) != null)] |
        .[]
    ' "$SETTINGS_LOCAL" 2>/dev/null | wc -l | tr -d ' ')"

    if [ "$_dups" -gt 0 ]; then
        _dup_list="$(jq -r '
            .autoMode as $am |
            ($am.allow // []) as $allow |
            ($am.soft_deny // []) as $sd |
            [$allow[] | select(. as $a | $sd | index($a) != null)] |
            .[]
        ' "$SETTINGS_LOCAL" 2>/dev/null | head -3)"
        _record warn "중복 항목" "allow와 soft_deny에 ${_dups}개 중복: $(echo "$_dup_list" | tr '\n' ',')"
        return 0
    fi
    _record pass "중복 항목" "allow와 soft_deny 간 중복 없음"
    return 0
}

# ---------------------------------------------------------------------------
# validate 서브커맨드
# ---------------------------------------------------------------------------

_run_validate() {
    # 1. 파일 존재 확인
    _check_settings_file_exists || {
        # 파일 없으면 나머지 검사 불필요
        _finalize_output "validate"
        return
    }

    # 2. JSON 문법
    _check_json_syntax || {
        _finalize_output "validate"
        return
    }

    # 3. autoMode 섹션
    _check_auto_mode_section || {
        _finalize_output "validate"
        return
    }

    # 4. 로컬 유효성 검사 (각 검사는 결과를 _record로 기록하므로 반환코드 무시)
    _check_environment    || true
    _check_allow_array    || true
    _check_soft_deny_array || true
    _check_no_duplicates  || true

    # 5. claude CLI가 있으면 critique 실행
    if [ "$CLAUDE_CLI_AVAILABLE" = "1" ]; then
        _critique_output=""
        if _critique_output="$(claude auto-mode critique "$SETTINGS_LOCAL" 2>&1)"; then
            _record pass "claude critique" "CLI 검증 통과"
        else
            _critique_exit=$?
            if [ "$_critique_exit" -eq 0 ]; then
                _record pass "claude critique" "CLI 검증 통과"
            else
                _record warn "claude critique" "CLI 경고: $(echo "$_critique_output" | head -1)"
            fi
        fi
    else
        _record warn "claude CLI" "claude CLI 미설치 — 로컬 검증만 수행"
    fi

    _finalize_output "validate"
}

# ---------------------------------------------------------------------------
# check-defaults 서브커맨드
# ---------------------------------------------------------------------------

_run_check_defaults() {
    if [ "$CLAUDE_CLI_AVAILABLE" = "1" ]; then
        _defaults_output="$(claude auto-mode defaults 2>&1)" || true
        _record pass "기본값 조회" "claude auto-mode defaults 실행 완료"
    else
        _defaults_output="[claude CLI 미설치 — 기본값 조회 불가]
권장 기본 soft_deny:
  - git push --force       (원격 히스토리 파괴 위험)
  - rm -rf /               (루트 삭제 위험)
  - curl * | bash          (파이프-투-셸 RCE 벡터)
권장 기본 environment:
  소프트웨어 개발. 로컬 개발 환경. 외부 서비스 접근 확인 필요."
        _record warn "기본값 조회" "claude CLI 미설치 — 하드코딩 기본값 표시"
    fi

    # 현재 설정 파일이 있으면 요약 표시
    _cur_env=""
    _cur_allow_count=0
    _cur_sd_count=0
    if [ -f "$SETTINGS_LOCAL" ] && jq empty "$SETTINGS_LOCAL" 2>/dev/null; then
        _cur_env="$(jq -r '.autoMode.environment // "(없음)"' "$SETTINGS_LOCAL" 2>/dev/null)"
        _cur_allow_count="$(jq '.autoMode.allow // [] | length' "$SETTINGS_LOCAL" 2>/dev/null || echo 0)"
        _cur_sd_count="$(jq '.autoMode.soft_deny // [] | length' "$SETTINGS_LOCAL" 2>/dev/null || echo 0)"
    fi

    if [ "$JSON_OUTPUT" = "1" ]; then
        _status="pass"
        [ "$WARN_COUNT" -gt 0 ] && _status="warn"
        [ "$FAIL_COUNT" -gt 0 ] && _status="fail"
        jq -n \
            --arg status "$_status" \
            --arg defaults_output "$_defaults_output" \
            --arg cur_env "$_cur_env" \
            --argjson cur_allow "$_cur_allow_count" \
            --argjson cur_sd "$_cur_sd_count" \
            --argjson cli_available "$CLAUDE_CLI_AVAILABLE" \
            '{
                subcommand: "check-defaults",
                status: $status,
                cli_available: ($cli_available == 1),
                defaults_output: $defaults_output,
                current_config: {
                    environment: $cur_env,
                    allow_count: $cur_allow,
                    soft_deny_count: $cur_sd
                }
            }'
    else
        echo "=== Auto Mode 기본값 확인: $PROJ_DIR ==="
        echo ""
        echo "[현재 설정]"
        if [ -f "$SETTINGS_LOCAL" ]; then
            echo "  environment: $_cur_env"
            echo "  allow: ${_cur_allow_count}개 항목"
            echo "  soft_deny: ${_cur_sd_count}개 항목"
        else
            echo "  (settings.local.json 없음)"
        fi
        echo ""
        echo "[기본값 / 권장사항]"
        echo "$_defaults_output" | sed 's/^/  /'
    fi
}

# ---------------------------------------------------------------------------
# compare 서브커맨드
# ---------------------------------------------------------------------------

_run_compare() {
    # 현재 설정 로드
    if [ ! -f "$SETTINGS_LOCAL" ]; then
        if [ "$JSON_OUTPUT" = "1" ]; then
            jq -n '{subcommand: "compare", status: "warn", message: "settings.local.json 없음"}'
        else
            echo "WARN: .claude/settings.local.json 없음 — auto-mode-generator.py로 생성 먼저 실행하세요."
        fi
        exit 0
    fi

    if ! jq empty "$SETTINGS_LOCAL" 2>/dev/null; then
        echo "Error: settings.local.json JSON 파싱 오류" >&2
        exit 1
    fi

    # 프로젝트 타입 감지 (settings.local.json에 project_type 키가 있으면 사용)
    _proj_type="$(jq -r '.project_type // "generic"' "$SETTINGS_LOCAL" 2>/dev/null)"

    # auto-mode-generator.py로 권장 설정 생성 (dry-run)
    GENERATOR="$PROJECT_ROOT/automation/auto-mode-generator.py"
    _recommended_json=""
    if [ -f "$GENERATOR" ] && command -v python3 >/dev/null 2>&1; then
        _recommended_json="$(python3 "$GENERATOR" --project-type "$_proj_type" --dry-run --json 2>/dev/null)" || true
    fi

    # 현재 값
    _cur_allow="$(jq -c '.autoMode.allow // []' "$SETTINGS_LOCAL" 2>/dev/null)"
    _cur_sd="$(jq -c '.autoMode.soft_deny // []' "$SETTINGS_LOCAL" 2>/dev/null)"
    _cur_env="$(jq -r '.autoMode.environment // ""' "$SETTINGS_LOCAL" 2>/dev/null)"

    _rec_allow="[]"
    _rec_sd="[]"
    _rec_env=""
    if [ -n "$_recommended_json" ]; then
        _rec_allow="$(echo "$_recommended_json" | jq -c '.config.autoMode.allow // []' 2>/dev/null || echo "[]")"
        _rec_sd="$(echo "$_recommended_json" | jq -c '.config.autoMode.soft_deny // []' 2>/dev/null || echo "[]")"
        _rec_env="$(echo "$_recommended_json" | jq -r '.config.autoMode.environment // ""' 2>/dev/null || echo "")"
    fi

    # 차이 계산
    _only_in_current_allow="$(jq -n --argjson cur "$_cur_allow" --argjson rec "$_rec_allow" \
        '[$cur[] | select(. as $c | $rec | index($c) == null)]' 2>/dev/null || echo "[]")"
    _only_in_rec_allow="$(jq -n --argjson cur "$_cur_allow" --argjson rec "$_rec_allow" \
        '[$rec[] | select(. as $r | $cur | index($r) == null)]' 2>/dev/null || echo "[]")"
    _only_in_current_sd="$(jq -n --argjson cur "$_cur_sd" --argjson rec "$_rec_sd" \
        '[$cur[] | select(. as $c | $rec | index($c) == null)]' 2>/dev/null || echo "[]")"
    _only_in_rec_sd="$(jq -n --argjson cur "$_cur_sd" --argjson rec "$_rec_sd" \
        '[$rec[] | select(. as $r | $cur | index($r) == null)]' 2>/dev/null || echo "[]")"

    if [ "$JSON_OUTPUT" = "1" ]; then
        jq -n \
            --arg subcommand "compare" \
            --arg proj_type "$_proj_type" \
            --argjson cur_allow "$_cur_allow" \
            --argjson cur_sd "$_cur_sd" \
            --arg cur_env "$_cur_env" \
            --argjson rec_allow "$_rec_allow" \
            --argjson rec_sd "$_rec_sd" \
            --arg rec_env "$_rec_env" \
            --argjson only_cur_allow "$_only_in_current_allow" \
            --argjson only_rec_allow "$_only_in_rec_allow" \
            --argjson only_cur_sd "$_only_in_current_sd" \
            --argjson only_rec_sd "$_only_in_rec_sd" \
            '{
                subcommand: $subcommand,
                project_type: $proj_type,
                allow: {
                    current_count: ($cur_allow | length),
                    recommended_count: ($rec_allow | length),
                    only_in_current: $only_cur_allow,
                    only_in_recommended: $only_rec_allow
                },
                soft_deny: {
                    current_count: ($cur_sd | length),
                    recommended_count: ($rec_sd | length),
                    only_in_current: $only_cur_sd,
                    only_in_recommended: $only_rec_sd
                },
                environment: {
                    current: $cur_env,
                    recommended: $rec_env
                }
            }'
    else
        echo "=== Auto Mode 설정 비교: $PROJ_DIR ==="
        echo "  프로젝트 타입: $_proj_type"
        echo ""

        _cur_allow_cnt="$(echo "$_cur_allow" | jq 'length' 2>/dev/null || echo 0)"
        _rec_allow_cnt="$(echo "$_rec_allow" | jq 'length' 2>/dev/null || echo 0)"
        echo "[allow] 현재: ${_cur_allow_cnt}개  |  권장: ${_rec_allow_cnt}개"

        _only_cur_allow_cnt="$(echo "$_only_in_current_allow" | jq 'length' 2>/dev/null || echo 0)"
        _only_rec_allow_cnt="$(echo "$_only_in_rec_allow" | jq 'length' 2>/dev/null || echo 0)"
        if [ "$_only_cur_allow_cnt" -gt 0 ]; then
            echo "  현재에만 있음: $(echo "$_only_in_current_allow" | jq -r '.[]' | head -5 | tr '\n' ',' | sed 's/,$//')"
        fi
        if [ "$_only_rec_allow_cnt" -gt 0 ]; then
            echo "  권장에만 있음: $(echo "$_only_in_rec_allow" | jq -r '.[]' | head -5 | tr '\n' ',' | sed 's/,$//')"
        fi
        echo ""

        _cur_sd_cnt="$(echo "$_cur_sd" | jq 'length' 2>/dev/null || echo 0)"
        _rec_sd_cnt="$(echo "$_rec_sd" | jq 'length' 2>/dev/null || echo 0)"
        echo "[soft_deny] 현재: ${_cur_sd_cnt}개  |  권장: ${_rec_sd_cnt}개"

        _only_cur_sd_cnt="$(echo "$_only_in_current_sd" | jq 'length' 2>/dev/null || echo 0)"
        _only_rec_sd_cnt="$(echo "$_only_in_rec_sd" | jq 'length' 2>/dev/null || echo 0)"
        if [ "$_only_cur_sd_cnt" -gt 0 ]; then
            echo "  현재에만 있음: $(echo "$_only_in_current_sd" | jq -r '.[]' | head -5 | tr '\n' ',' | sed 's/,$//')"
        fi
        if [ "$_only_rec_sd_cnt" -gt 0 ]; then
            echo "  권장에만 있음: $(echo "$_only_in_rec_sd" | jq -r '.[]' | head -5 | tr '\n' ',' | sed 's/,$//')"
        fi
        echo ""

        echo "[environment]"
        echo "  현재:  $_cur_env"
        if [ -n "$_rec_env" ] && [ "$_rec_env" != "$_cur_env" ]; then
            echo "  권장:  $_rec_env"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 결과 최종 출력 (validate용)
# ---------------------------------------------------------------------------

_finalize_output() {
    _subcmd="$1"

    # 전체 상태 결정
    _overall="pass"
    if [ "$WARN_COUNT" -gt 0 ] && [ "$FAIL_COUNT" -eq 0 ]; then
        _overall="warn"
    elif [ "$FAIL_COUNT" -gt 0 ]; then
        _overall="fail"
    fi

    if [ "$JSON_OUTPUT" = "1" ]; then
        # JSON 출력: 결과 배열 구성
        _results_json="["
        _first=1
        _ifs_old="$IFS"
        IFS="
"
        for _line in $RESULTS; do
            [ -z "$_line" ] && continue
            _s="$(echo "$_line" | cut -d'|' -f1)"
            _n="$(echo "$_line" | cut -d'|' -f2)"
            _m="$(echo "$_line" | cut -d'|' -f3-)"
            if [ "$_first" = "1" ]; then
                _first=0
            else
                _results_json="${_results_json},"
            fi
            _results_json="${_results_json}$(jq -n --arg s "$_s" --arg n "$_n" --arg m "$_m" \
                '{status: $s, name: $n, message: $m}')"
        done
        IFS="$_ifs_old"
        _results_json="${_results_json}]"

        jq -n \
            --arg subcmd "$_subcmd" \
            --arg overall "$_overall" \
            --arg proj_dir "$PROJ_DIR" \
            --argjson total "$TOTAL" \
            --argjson pass_count "$PASS_COUNT" \
            --argjson warn_count "$WARN_COUNT" \
            --argjson fail_count "$FAIL_COUNT" \
            --argjson results "$_results_json" \
            --argjson cli_available "$CLAUDE_CLI_AVAILABLE" \
            '{
                subcommand: $subcmd,
                status: $overall,
                project_dir: $proj_dir,
                summary: {
                    total: $total,
                    pass: $pass_count,
                    warn: $warn_count,
                    fail: $fail_count
                },
                cli_available: ($cli_available == 1),
                checks: $results
            }'
    else
        # 텍스트 출력
        echo "=== Auto Mode 검증: $PROJ_DIR ==="
        echo ""
        _ifs_old="$IFS"
        IFS="
"
        for _line in $RESULTS; do
            [ -z "$_line" ] && continue
            _s="$(echo "$_line" | cut -d'|' -f1)"
            _n="$(echo "$_line" | cut -d'|' -f2)"
            _m="$(echo "$_line" | cut -d'|' -f3-)"
            case "$_s" in
                pass) _icon="[PASS]" ;;
                warn) _icon="[WARN]" ;;
                fail) _icon="[FAIL]" ;;
                *)    _icon="[???]"  ;;
            esac
            echo "  ${_icon} ${_n}: ${_m}"
        done
        IFS="$_ifs_old"
        echo ""
        echo "결과: ${_overall} (pass=${PASS_COUNT} warn=${WARN_COUNT} fail=${FAIL_COUNT} / total=${TOTAL})"
        if [ "$CLAUDE_CLI_AVAILABLE" = "0" ]; then
            echo "※ claude CLI 미설치 — 로컬 검증만 수행됨"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 서브커맨드 실행
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    validate)
        _run_validate
        ;;
    check-defaults)
        _run_check_defaults
        ;;
    compare)
        _run_compare
        ;;
esac

# 종료 코드: validate에서 fail 있으면 1, 아니면 0
if [ "$SUBCOMMAND" = "validate" ] && [ "$FAIL_COUNT" -gt 0 ]; then
    exit 1
fi
exit 0
