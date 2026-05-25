#!/bin/sh
# orchestrator/parallel-planner.sh — Parallel execution strategy planner
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh orchestrator/parallel-planner.sh <subcommand> [args] [options]
#
# Subcommands:
#   recommend       <project_dir>                         — Recommend parallel strategy
#   plan-teams      <project_dir> "<task_description>"    — Plan Agent Teams setup
#   plan-batch      <project_dir> "<pattern>" "<instr>"   — Plan /batch execution
#   plan-background <project_dir> "<task>"                — Plan background agent usage
#   estimate-cost   "<strategy>" <agent_count> <tokens>   — Estimate cost
#
# Options:
#   --json               JSON output
#   --register           (plan-batch only) Register as custom command
#   --model <opus|sonnet|haiku>  (estimate-cost) Model to use for cost calculation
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
TASK_DESC=""
PATTERN=""
INSTRUCTION=""
STRATEGY=""
AGENT_COUNT=""
ESTIMATED_TOKENS=""
JSON_OUTPUT=0
REGISTER_CMD=0
MODEL_OPT="sonnet"

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            model) MODEL_OPT="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)      JSON_OUTPUT=1 ;;
        --register)  REGISTER_CMD=1 ;;
        --model)     _next_flag="model" ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            elif [ -z "$TASK_DESC" ]; then
                TASK_DESC="$_arg"
            elif [ -z "$PATTERN" ]; then
                PATTERN="$_arg"
            elif [ -z "$INSTRUCTION" ]; then
                INSTRUCTION="$_arg"
            fi
            ;;
    esac
done

# For estimate-cost, reinterpret positional args differently:
# estimate-cost "<strategy>" <agent_count> <estimated_tokens>
if [ "$SUBCOMMAND" = "estimate-cost" ]; then
    STRATEGY="$PROJ_DIR"
    AGENT_COUNT="$TASK_DESC"
    ESTIMATED_TOKENS="$PATTERN"
fi

if [ -z "$SUBCOMMAND" ]; then
    cat >&2 <<'EOF'
사용법: sh orchestrator/parallel-planner.sh <subcommand> [args] [options]

서브커맨드:
  recommend       <project_dir>                         — 병렬 실행 전략 추천
  plan-teams      <project_dir> "<task_description>"    — Agent Teams 계획
  plan-batch      <project_dir> "<pattern>" "<instr>"   — /batch 실행 계획
  plan-background <project_dir> "<task>"                — 배경 에이전트 계획
  estimate-cost   "<strategy>" <agent_count> <tokens>   — 비용 추정

옵션:
  --json               JSON 출력
  --register           (plan-batch) 커스텀 커맨드로 등록
  --model <opus|sonnet|haiku>  (estimate-cost) 비용 계산 모델
EOF
    exit 2
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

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

_derive_project_id() {
    if [ -n "$PROJECT_ID" ]; then
        echo "$PROJECT_ID"
        return
    fi
    basename "$PROJ_DIR" | tr ' /' '__' | tr -cd 'A-Za-z0-9_-'
}

# _load_profile: load project profile from registry; sets profile fields as variables
# Sets: PROF_COMPLEXITY, PROF_MODULE_COUNT, PROF_TYPE, PROF_PATTERN,
#       PROF_PARALLELIZABLE, PROF_BG_CANDIDATES, PROF_BATCH_PATTERNS
_load_profile() {
    _pid="$1"
    _profile_file="$HARNESS_REGISTRY_DIR/projects/${_pid}.json"

    if [ ! -f "$_profile_file" ]; then
        # Defaults when no profile exists
        PROF_COMPLEXITY="medium"
        PROF_MODULE_COUNT=1
        PROF_TYPE="hybrid"
        PROF_PATTERN="subagent"
        PROF_PARALLELIZABLE=""
        PROF_BG_CANDIDATES=""
        PROF_BATCH_PATTERNS=""
        return 1
    fi

    check_jq || exit 1

    PROF_COMPLEXITY=$(jq -r '.complexity // "medium"' "$_profile_file")
    PROF_TYPE=$(jq -r '.project_type // "hybrid"' "$_profile_file")
    PROF_PATTERN=$(jq -r '.parallel_strategy.recommended_pattern // "subagent"' "$_profile_file")

    # Module count from parallelizable_modules array
    _par_raw=$(jq -r '.parallel_strategy.parallelizable_modules // [] | length' "$_profile_file" 2>/dev/null || echo 0)
    PROF_MODULE_COUNT="${_par_raw:-0}"

    # Comma-separated parallelizable module names
    PROF_PARALLELIZABLE=$(jq -r '.parallel_strategy.parallelizable_modules // [] | join(", ")' "$_profile_file" 2>/dev/null || echo "")

    # Background agent candidates
    PROF_BG_CANDIDATES=$(jq -r '.parallel_strategy.background_agent_candidates // [] | join(", ")' "$_profile_file" 2>/dev/null || echo "")

    # Batch patterns from cost_estimate
    PROF_BATCH_PATTERNS=$(jq -r '.cost_estimate.batch_patterns // [] | join(", ")' "$_profile_file" 2>/dev/null || echo "")

    return 0
}

# _count_files: count files matching a glob pattern in a directory
_count_files() {
    _dir="$1"
    _pat="$2"
    # Use find with name pattern; convert glob like "src/**/*.py" to find -name "*.py"
    _name=$(basename "$_pat" | sed 's/\*\*/*/g')
    _dir_prefix=$(dirname "$_pat" | sed "s|^\./||; s|\*\*.*||; s|^$|.|")
    _search_dir="$_dir/$_dir_prefix"
    [ -d "$_search_dir" ] || _search_dir="$_dir"
    find "$_search_dir" -name "$_name" 2>/dev/null | wc -l | tr -d ' '
}

# _json_escape: escape a string for JSON embedding
_json_escape() {
    printf '%s' "$1" | python3 -c "import sys,json; print(json.dumps(sys.stdin.read()))" 2>/dev/null || printf '"%s"' "$1"
}

# ---------------------------------------------------------------------------
# Pricing constants (matching core/cost-tracker.py)
# ---------------------------------------------------------------------------
# Per 1M tokens (input_price / output_price)
# We use a simple average for estimation: (input + output) / 2

_price_per_1m() {
    _model="$1"
    case "$_model" in
        opus)   echo "45" ;;   # (15 + 75) / 2
        sonnet) echo "9"  ;;   # (3 + 15) / 2
        haiku)  echo "2"  ;;   # (0.8 + 4) / 2 ≈ 2
        *)      echo "9"  ;;   # default sonnet
    esac
}

# _calc_cost_usd: integer-safe USD calculation
# cost_usd = tokens * price_per_1m / 1_000_000  (output as X.XX string)
_calc_cost_usd() {
    _tokens="$1"
    _price_1m="$2"
    python3 -c "print(f'{${_tokens} * ${_price_1m} / 1_000_000:.4f}')" 2>/dev/null \
        || echo "0.0000"
}

_calc_cost_py() {
    # Safe python3 calc; args: tokens price_per_1m
    python3 - "$1" "$2" <<'PYEOF'
import sys
tokens = int(sys.argv[1])
price  = float(sys.argv[2])
total  = tokens * price / 1_000_000
print(f"{total:.4f}")
PYEOF
}

# ---------------------------------------------------------------------------
# Subcommand: recommend
# ---------------------------------------------------------------------------

cmd_recommend() {
    _assert_proj_dir
    _pid=$(_derive_project_id)

    _profile_found=1
    _load_profile "$_pid" || _profile_found=0

    # --- Decision tree ---
    # 1. Team communication needed? → Agent Teams
    # 2. Independent + many files? → /batch
    # 3. Independent + few files?  → Background agents
    # 4. Sequential dependency?    → Subagents (not parallel)

    _strategy=""
    _rationale=""

    # Heuristic: complexity=high AND 3+ independent modules → Agent Teams
    if [ "$PROF_COMPLEXITY" = "high" ] && [ "$PROF_MODULE_COUNT" -ge 3 ]; then
        _strategy="agent-teams"
        _rationale="복잡도 high + 독립 모듈 ${PROF_MODULE_COUNT}개 → 팀원 간 소통이 필요한 병렬 협업 작업에 Agent Teams 적합"
    elif [ "$PROF_COMPLEXITY" = "high" ] && [ "$PROF_MODULE_COUNT" -ge 2 ]; then
        _strategy="agent-teams"
        _rationale="복잡도 high + 독립 모듈 ${PROF_MODULE_COUNT}개 → Agent Teams 또는 /batch 고려"
    else
        # Check batch_patterns to suggest /batch
        if [ -n "$PROF_BATCH_PATTERNS" ]; then
            _strategy="batch"
            _rationale="일괄 처리 패턴 발견 (${PROF_BATCH_PATTERNS}) → /batch 우선 추천 (독립 파일 병렬 변환)"
        elif [ -n "$PROF_BG_CANDIDATES" ]; then
            _strategy="background"
            _rationale="배경 에이전트 후보 발견 (${PROF_BG_CANDIDATES}) → 비차단 병렬 작업에 배경 에이전트 적합"
        else
            _strategy="subagent"
            _rationale="독립 모듈 부족 또는 순차 의존성 → 서브에이전트(호출-결과 패턴) 권장"
        fi
    fi

    # Fallback from profile pattern
    if [ "$_profile_found" -eq 0 ]; then
        _strategy="subagent"
        _rationale="프로파일 없음 → 기본값: 서브에이전트. '/harness init'으로 프로파일을 먼저 생성하세요."
    fi

    # Build output
    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _parallelizable_json=$(printf '[]')
        [ -n "$PROF_PARALLELIZABLE" ] && _parallelizable_json=$(printf '%s' "$PROF_PARALLELIZABLE" | python3 -c "import sys,json; parts=[p.strip() for p in sys.stdin.read().split(',') if p.strip()]; print(json.dumps(parts))" 2>/dev/null || printf '[]')
        _bg_json=$(printf '[]')
        [ -n "$PROF_BG_CANDIDATES" ] && _bg_json=$(printf '%s' "$PROF_BG_CANDIDATES" | python3 -c "import sys,json; parts=[p.strip() for p in sys.stdin.read().split(',') if p.strip()]; print(json.dumps(parts))" 2>/dev/null || printf '[]')

        printf '{"subcommand":"recommend","project_dir":"%s","project_id":"%s","profile_found":%s,"complexity":"%s","module_count":%d,"recommended_strategy":"%s","rationale":"%s","parallelizable_modules":%s,"background_agent_candidates":%s}\n' \
            "$PROJ_DIR" "$_pid" \
            "$([ "$_profile_found" -eq 1 ] && echo 'true' || echo 'false')" \
            "$PROF_COMPLEXITY" "$PROF_MODULE_COUNT" \
            "$_strategy" "$_rationale" \
            "$_parallelizable_json" "$_bg_json"
    else
        echo "=== 병렬 실행 전략 추천 ==="
        echo "  프로젝트:   $PROJ_DIR"
        echo "  프로젝트ID: $_pid"
        if [ "$_profile_found" -eq 0 ]; then
            echo "  프로파일:   없음 (기본값 사용)"
        else
            echo "  복잡도:     $PROF_COMPLEXITY"
            echo "  독립 모듈:  $PROF_MODULE_COUNT개${PROF_PARALLELIZABLE:+ ($PROF_PARALLELIZABLE)}"
        fi
        echo ""
        case "$_strategy" in
            agent-teams)
                echo "  [권장] Agent Teams"
                echo "  근거: $_rationale"
                echo ""
                echo "  다음 단계:"
                echo "    sh orchestrator/parallel-planner.sh plan-teams \"$PROJ_DIR\" \"<작업 설명>\""
                ;;
            batch)
                echo "  [권장] /batch"
                echo "  근거: $_rationale"
                echo ""
                echo "  다음 단계:"
                echo "    sh orchestrator/parallel-planner.sh plan-batch \"$PROJ_DIR\" \"<파일 패턴>\" \"<지시사항>\""
                ;;
            background)
                echo "  [권장] 배경 에이전트 (Ctrl+B)"
                echo "  근거: $_rationale"
                echo ""
                echo "  다음 단계:"
                echo "    sh orchestrator/parallel-planner.sh plan-background \"$PROJ_DIR\" \"<작업>\""
                ;;
            subagent)
                echo "  [권장] 서브에이전트 (병렬 불필요)"
                echo "  근거: $_rationale"
                echo ""
                echo "  참고: 순차적 의존성이 있거나 단순 작업은 서브에이전트로 충분합니다."
                ;;
        esac
        if [ -n "$PROF_BG_CANDIDATES" ] && [ "$_strategy" != "background" ]; then
            echo "  배경 에이전트 후보: $PROF_BG_CANDIDATES"
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Subcommand: plan-teams
# ---------------------------------------------------------------------------

cmd_plan_teams() {
    _assert_proj_dir
    if [ -z "$TASK_DESC" ]; then
        echo "오류: 작업 설명이 필요합니다." >&2
        echo "사용법: plan-teams <project_dir> \"<task_description>\"" >&2
        exit 2
    fi

    _pid=$(_derive_project_id)
    _load_profile "$_pid" || true   # use defaults on missing profile

    # Team size: 3-5 recommended; warn if modules suggest >5
    _team_size=3
    if [ "$PROF_MODULE_COUNT" -ge 5 ]; then
        _team_size=5
        _size_warn=1
    elif [ "$PROF_MODULE_COUNT" -ge 4 ]; then
        _team_size=4
        _size_warn=0
    elif [ "$PROF_MODULE_COUNT" -ge 3 ]; then
        _team_size=3
        _size_warn=0
    else
        _team_size=3
        _size_warn=0
    fi

    # Base cost multiplier: Agent Teams ~7x per session per teammate
    _teammate_count=$((_team_size - 1))
    _cost_multiplier=$((_teammate_count * 7))

    # Worktree branch prefix from project ID
    _branch_prefix="feature/$(echo "$_pid" | tr '_' '-')"

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        # Build roles array JSON
        _roles_json="["
        _roles_json="${_roles_json}{\"role\":\"lead\",\"model\":\"opus\",\"memory\":\"project\",\"isolation\":\"none\",\"effort\":\"high\",\"color\":\"blue\"}"

        _i=1
        _mod_list="$PROF_PARALLELIZABLE"
        # Build teammate entries
        while [ "$_i" -le "$_teammate_count" ]; do
            _role_name="teammate-$_i"
            # Try to use module name if available
            if [ -n "$_mod_list" ]; then
                _mod=$(echo "$_mod_list" | cut -d',' -f"$_i" | tr -d ' ')
                if [ -n "$_mod" ]; then _role_name="$_mod-agent"; fi
            fi
            _colors="yellow green cyan magenta"
            _color=$(echo "$_colors" | tr ' ' '\n' | sed -n "${_i}p")
            if [ -z "$_color" ]; then _color="white"; fi

            _roles_json="${_roles_json},{\"role\":\"${_role_name}\",\"model\":\"opus\",\"memory\":\"project\",\"isolation\":\"worktree\",\"effort\":\"high\",\"color\":\"${_color}\"}"
            _i=$((_i + 1))
        done
        _roles_json="${_roles_json}]"

        if [ "${_size_warn:-0}" -eq 1 ]; then _warn_json="true"; else _warn_json="false"; fi

        printf '{"subcommand":"plan-teams","project_dir":"%s","project_id":"%s","task":"%s","team_size":%d,"teammate_count":%d,"cost_multiplier_x":%d,"size_warn":%s,"required_env":"CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1","required_model":"opus","roles":%s,"worktree_branch_prefix":"%s"}\n' \
            "$PROJ_DIR" "$_pid" "$TASK_DESC" \
            "$_team_size" "$_teammate_count" "$_cost_multiplier" \
            "$_warn_json" "$_roles_json" "$_branch_prefix"
    else
        echo "=== Agent Teams 계획 ==="
        echo "  프로젝트:   $PROJ_DIR"
        echo "  작업:       $TASK_DESC"
        echo ""
        echo "  팀 구성:"
        printf "    팀 크기:  %d명 (리드 1 + 팀메이트 %d)\n" "$_team_size" "$_teammate_count"
        if [ "${_size_warn:-0}" -eq 1 ]; then
            echo "    경고: 팀 크기 5 초과 시 조율 오버헤드 > 병렬 이득"
        fi
        echo "    비용 배율: 세션당 팀메이트 ~7x → 총 약 ${_cost_multiplier}x"
        echo ""
        echo "  --- AGENTS.md 호환 정의 ---"
        echo ""
        echo "  # 팀 리드"
        echo "  ---"
        echo "  name: ${_pid}-lead"
        echo "  model: claude-opus-4-6"
        echo "  memory: project"
        echo "  isolation: none"
        echo "  effort: high"
        echo "  color: blue"
        echo "  ---"
        echo "  역할: 전체 조율, 작업 분배, 최종 통합"
        echo ""

        _i=1
        while [ "$_i" -le "$_teammate_count" ]; do
            _role_name="teammate-$_i"
            if [ -n "$PROF_PARALLELIZABLE" ]; then
                _mod=$(echo "$PROF_PARALLELIZABLE" | cut -d',' -f"$_i" | tr -d ' ')
                if [ -n "$_mod" ]; then _role_name="$_mod-agent"; fi
            fi
            _colors="yellow green cyan magenta"
            _color=$(echo "$_colors" | tr ' ' '\n' | sed -n "${_i}p")
            if [ -z "$_color" ]; then _color="white"; fi

            echo "  # 팀메이트 $_i"
            echo "  ---"
            echo "  name: ${_pid}-${_role_name}"
            echo "  model: claude-opus-4-6"
            echo "  memory: project"
            echo "  isolation: worktree"
            echo "  effort: high"
            echo "  color: $_color"
            echo "  ---"
            echo "  역할: 독립 모듈 담당 (피어 메시징으로 리드와 소통)"
            echo ""
            _i=$((_i + 1))
        done

        echo "  --- 워크트리 설정 ---"
        echo ""
        _i=1
        while [ "$_i" -le "$_teammate_count" ]; do
            printf "    git worktree add ../%s-agent%d -b %s-agent%d\n" \
                "$_pid" "$_i" "$_branch_prefix" "$_i"
            _i=$((_i + 1))
        done
        echo ""
        echo "  --- 필수 환경 ---"
        echo "    export CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1"
        echo "    모델: Opus 4.6 필수"
        echo "    네비게이션: Shift+Up/Down 으로 팀메이트 간 이동"
        echo "    피어 메시징: 팀메이트가 직접 소통 (리드 경유 불필요)"
        echo ""
        echo "  참고: /harness parallel 커맨드로 전체 흐름 실행 가능"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Subcommand: plan-batch
# ---------------------------------------------------------------------------

cmd_plan_batch() {
    _assert_proj_dir
    if [ -z "$TASK_DESC" ]; then
        echo "오류: 파일 패턴이 필요합니다." >&2
        echo "사용법: plan-batch <project_dir> \"<pattern>\" \"<instruction>\"" >&2
        exit 2
    fi

    # TASK_DESC = pattern, PATTERN = instruction (positional shift)
    _file_pattern="$TASK_DESC"
    _instr="$PATTERN"
    [ -z "$_instr" ] && _instr="(지시사항 없음)"

    _pid=$(_derive_project_id)

    # Count matching files
    _file_count=$(_count_files "$PROJ_DIR" "$_file_pattern")
    if [ -z "$_file_count" ]; then _file_count=0; fi

    # Parallel agents: min(file_count, 10)
    if [ "$_file_count" -le 0 ]; then
        _parallel_agents=1
    elif [ "$_file_count" -ge 10 ]; then
        _parallel_agents=10
    else
        _parallel_agents="$_file_count"
    fi

    # Cost estimation per file: assume 5000 tokens per file at sonnet pricing
    # sonnet: avg $9/1M → 5000 tokens = $0.0450/file; but simplified:
    _tokens_per_file=5000
    _price_1m=9  # sonnet average
    _cost_per_file=$(_calc_cost_py "$_tokens_per_file" "$_price_1m")
    _total_tokens_batch=$(( _tokens_per_file * _file_count ))
    _total_cost_approx=$(_calc_cost_py "$_total_tokens_batch" "$_price_1m")

    # Generate /batch command string
    _batch_cmd="/batch \"${_instr}\" ${_file_pattern}"

    if [ "$REGISTER_CMD" -eq 1 ]; then
        # Register as custom command in .claude/commands/
        _cmd_dir="$PROJ_DIR/.claude/commands"
        mkdir -p "$_cmd_dir"
        _cmd_slug=$(echo "$_file_pattern" | tr -cd 'A-Za-z0-9' | tr 'A-Z' 'a-z')
        _cmd_file="$_cmd_dir/batch-${_cmd_slug}.md"
        cat > "$_cmd_file" <<CMD_EOF
# /batch-${_cmd_slug}

${_instr}

대상 패턴: \`${_file_pattern}\`
CMD_EOF
        _register_status="registered"
        _register_path="$_cmd_file"
    else
        _register_status="not-registered"
        _register_path=""
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _batch_cmd_json=$(_json_escape "$_batch_cmd")
        printf '{"subcommand":"plan-batch","project_dir":"%s","project_id":"%s","pattern":"%s","instruction":"%s","file_count":%d,"parallel_agents":%d,"tokens_per_file":%d,"cost_per_file_usd":"%s","estimated_total_cost_usd":"%s","batch_command":%s,"register_status":"%s","register_path":"%s"}\n' \
            "$PROJ_DIR" "$_pid" \
            "$_file_pattern" "$_instr" \
            "$_file_count" "$_parallel_agents" \
            "$_tokens_per_file" "$_cost_per_file" "$_total_cost_approx" \
            "$_batch_cmd_json" \
            "$_register_status" "$_register_path"
    else
        echo "=== /batch 실행 계획 ==="
        echo "  프로젝트:   $PROJ_DIR"
        echo "  파일 패턴:  $_file_pattern"
        echo "  지시사항:   $_instr"
        echo ""
        echo "  분석 결과:"
        printf "    대상 파일:       %d개\n" "$_file_count"
        printf "    병렬 에이전트:   %d개 (최대 10개)\n" "$_parallel_agents"
        echo ""
        echo "  비용 추정 (Sonnet 기준):"
        printf "    파일당:          \$%s (약 %d 토큰 가정)\n" "$_cost_per_file" "$_tokens_per_file"
        printf "    전체 추정:       \$%s\n" "$_total_cost_approx"
        echo ""
        echo "  /batch 커맨드:"
        printf "    %s\n" "$_batch_cmd"
        echo ""
        if [ "$REGISTER_CMD" -eq 1 ]; then
            echo "  커스텀 커맨드 등록됨: $_register_path"
        else
            echo "  커스텀 커맨드 등록: --register 플래그 추가 시 자동 등록"
        fi
        echo ""
        if [ "$_file_count" -eq 0 ]; then
            echo "  경고: 패턴 '$_file_pattern' 에 일치하는 파일이 없습니다."
            echo "  패턴 형식 예: 'src/**/*.py', '**/*.ts', '*.json'"
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Subcommand: plan-background
# ---------------------------------------------------------------------------

cmd_plan_background() {
    _assert_proj_dir
    if [ -z "$TASK_DESC" ]; then
        echo "오류: 작업 설명이 필요합니다." >&2
        echo "사용법: plan-background <project_dir> \"<task>\"" >&2
        exit 2
    fi

    _pid=$(_derive_project_id)
    _load_profile "$_pid" || true

    # Recommend number of background agents: max 3
    # Heuristic: use candidate count from profile, else 1
    _candidate_count=1
    if [ -n "$PROF_BG_CANDIDATES" ]; then
        _candidate_count=$(echo "$PROF_BG_CANDIDATES" | tr ',' '\n' | grep -c '.' 2>/dev/null || echo 1)
    fi
    if [ "$_candidate_count" -gt 3 ]; then _candidate_count=3; fi
    if [ "$_candidate_count" -lt 1 ]; then _candidate_count=1; fi

    # Worktree flag recommendation: if task description suggests file modification
    _needs_worktree=0
    _task_lower=$(echo "$TASK_DESC" | tr 'A-Z' 'a-z')
    case "$_task_lower" in
        *수정*|*변경*|*리팩터*|*생성*|*삭제*|*write*|*modify*|*refactor*|*create*|*update*|*edit*)
            _needs_worktree=1
            ;;
    esac

    # Cost estimation: background agents use sonnet by default
    # Assume 10000 tokens per task at sonnet pricing
    _tokens_per_task=10000
    _price_1m=9
    _cost_per_agent=$(_calc_cost_py "$_tokens_per_task" "$_price_1m")
    _total_tokens_bg=$(( _tokens_per_task * _candidate_count ))
    _total_cost=$(_calc_cost_py "$_total_tokens_bg" "$_price_1m")

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        if [ "$_needs_worktree" -eq 1 ]; then _worktree_json="true"; else _worktree_json="false"; fi
        _bg_array=$(printf '%s' "${PROF_BG_CANDIDATES:-}" | python3 -c "import sys,json; parts=[p.strip() for p in sys.stdin.read().split(',') if p.strip()]; print(json.dumps(parts))" 2>/dev/null || printf '[]')

        printf '{"subcommand":"plan-background","project_dir":"%s","project_id":"%s","task":"%s","recommended_agents":%d,"worktree_recommended":%s,"tokens_per_task":%d,"cost_per_agent_usd":"%s","estimated_total_cost_usd":"%s","background_candidates":%s}\n' \
            "$PROJ_DIR" "$_pid" "$TASK_DESC" \
            "$_candidate_count" "$_worktree_json" \
            "$_tokens_per_task" "$_cost_per_agent" "$_total_cost" \
            "$_bg_array"
    else
        echo "=== 배경 에이전트 계획 ==="
        echo "  프로젝트:  $PROJ_DIR"
        echo "  작업:      $TASK_DESC"
        echo ""
        echo "  추천 구성:"
        printf "    배경 에이전트 수: %d개 (세션당 최대 3개)\n" "$_candidate_count"
        if [ "$_needs_worktree" -eq 1 ]; then
            echo "    --worktree:       권장 (파일 수정 작업 — 충돌 방지)"
        else
            echo "    --worktree:       선택 (파일 미수정 작업)"
        fi
        if [ -n "$PROF_BG_CANDIDATES" ]; then
            echo "    후보 작업:        $PROF_BG_CANDIDATES"
        fi
        echo ""
        echo "  비용 추정 (Sonnet 기준):"
        printf "    에이전트당:       \$%s (약 %d 토큰 가정)\n" "$_cost_per_agent" "$_tokens_per_task"
        printf "    전체 추정:        \$%s\n" "$_total_cost"
        echo ""
        echo "  사용 방법:"
        echo "    1. Claude Code에서 작업 시작"
        echo "    2. Ctrl+B → 현재 실행을 배경으로 전환"
        echo "    3. 메인 세션에서 다른 작업 계속 진행"
        echo "    4. 배경 에이전트 완료 시 결과 자동 반환"
        echo "    5. Ctrl+F → 모든 배경 에이전트 일괄 종료"
        echo ""
        if [ "$_needs_worktree" -eq 1 ]; then
            echo "  파일 수정 작업 시 워크트리 사용 권장:"
            printf "    git worktree add ../%s-bg -b bg/%s\n" "$_pid" "$_pid"
        fi
        echo ""
        echo "  주의: 동시 배경 에이전트 3개 이내 권장 (메모리 + 비용)"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Subcommand: estimate-cost
# ---------------------------------------------------------------------------

cmd_estimate_cost() {
    if [ -z "$STRATEGY" ]; then
        echo "오류: 전략 인수가 필요합니다." >&2
        echo "사용법: estimate-cost \"<strategy>\" <agent_count> <estimated_tokens>" >&2
        echo "  전략: agent-teams, batch, background, subagent" >&2
        exit 2
    fi
    if [ -z "$AGENT_COUNT" ]; then
        echo "오류: agent_count 인수가 필요합니다." >&2
        exit 2
    fi
    if [ -z "$ESTIMATED_TOKENS" ]; then
        echo "오류: estimated_tokens 인수가 필요합니다." >&2
        exit 2
    fi

    # Validate numeric args
    case "$AGENT_COUNT" in
        ''|*[!0-9]*) echo "오류: agent_count는 정수여야 합니다." >&2; exit 2 ;;
    esac
    case "$ESTIMATED_TOKENS" in
        ''|*[!0-9]*) echo "오류: estimated_tokens는 정수여야 합니다." >&2; exit 2 ;;
    esac

    _model="$MODEL_OPT"
    case "$_model" in
        opus|sonnet|haiku) ;;
        *) echo "오류: 알 수 없는 모델: $_model (opus|sonnet|haiku 중 선택)" >&2; exit 2 ;;
    esac

    _price_1m=$(_price_per_1m "$_model")

    # Strategy-specific multipliers
    case "$STRATEGY" in
        agent-teams)
            # ~7x per session per teammate; agent_count includes lead
            _teammate_count=$(( AGENT_COUNT - 1 ))
            if [ "$_teammate_count" -lt 0 ]; then _teammate_count=0; fi
            _total_tokens=$(( ESTIMATED_TOKENS * ( 1 + _teammate_count * 7 ) ))
            _strategy_note="Agent Teams: 팀메이트 ${_teammate_count}명 × 7x 배율 적용"
            ;;
        batch)
            # Each agent processes its share independently; no multiplier, but all run in parallel
            _total_tokens=$(( ESTIMATED_TOKENS * AGENT_COUNT ))
            _strategy_note="/batch: ${AGENT_COUNT}개 에이전트 병렬 (50% Batch API 할인 미적용)"
            ;;
        background)
            # Background agents: standard cost per agent
            _total_tokens=$(( ESTIMATED_TOKENS * AGENT_COUNT ))
            _strategy_note="배경 에이전트: ${AGENT_COUNT}개 × 표준 비용"
            ;;
        subagent)
            # Sequential; tokens is total across all calls
            _total_tokens="$ESTIMATED_TOKENS"
            _strategy_note="서브에이전트: 순차 실행, 병렬 배율 없음"
            ;;
        *)
            echo "오류: 알 수 없는 전략: $STRATEGY (agent-teams|batch|background|subagent)" >&2
            exit 2
            ;;
    esac

    _estimated_usd=$(_calc_cost_py "$_total_tokens" "$_price_1m")
    _tokens_per_agent=$(( _total_tokens / AGENT_COUNT ))
    _per_agent_usd=$(_calc_cost_py "$_tokens_per_agent" "$_price_1m")

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"subcommand":"estimate-cost","strategy":"%s","model":"%s","agent_count":%d,"input_tokens":%d,"total_tokens":%d,"estimated_usd":"%s","per_agent_usd":"%s","note":"%s"}\n' \
            "$STRATEGY" "$_model" "$AGENT_COUNT" "$ESTIMATED_TOKENS" \
            "$_total_tokens" "$_estimated_usd" "$_per_agent_usd" \
            "$_strategy_note"
    else
        echo "=== 비용 추정 ==="
        printf "  전략:           %s\n" "$STRATEGY"
        printf "  모델:           %s\n" "$_model"
        printf "  에이전트 수:    %d\n" "$AGENT_COUNT"
        printf "  입력 토큰:      %d\n" "$ESTIMATED_TOKENS"
        printf "  총 토큰:        %d\n" "$_total_tokens"
        echo ""
        printf "  추정 비용:      \$%s USD\n" "$_estimated_usd"
        printf "  에이전트당:     \$%s USD\n" "$_per_agent_usd"
        echo ""
        echo "  근거: $_strategy_note"
        echo "  모델 단가: \$${_price_1m}/1M 토큰 (입출력 평균)"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    recommend)        cmd_recommend ;;
    plan-teams)       cmd_plan_teams ;;
    plan-batch)       cmd_plan_batch ;;
    plan-background)  cmd_plan_background ;;
    estimate-cost)    cmd_estimate_cost ;;
    *)
        echo "알 수 없는 서브커맨드: $SUBCOMMAND" >&2
        echo "유효한 서브커맨드: recommend, plan-teams, plan-batch, plan-background, estimate-cost" >&2
        exit 2
        ;;
esac
