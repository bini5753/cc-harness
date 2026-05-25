#!/bin/sh
# orchestrator/worktree-manager.sh — Git worktree manager for Agent Teams, /batch, background agents
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh orchestrator/worktree-manager.sh <subcommand> [args] [options]
#
# 서브커맨드:
#   create        <project_dir> <branch_name>  — 새 워크트리 생성
#   remove        <worktree_path>              — 워크트리 제거
#   list          <project_dir>               — 활성 워크트리 목록
#   cleanup       <project_dir>               — 고아 워크트리 정리
#   setup-agents  <project_dir> <count>       — 다중 에이전트용 워크트리 일괄 생성
#
# Options:
#   --json              JSON 출력
#   --dry-run           실제 변경 없이 미리보기
#   --sparse "<paths>"  Sparse-checkout 경로 (공백 구분)
#   --delete-branch     remove 시 브랜치 삭제
#
# Exit codes:
#   0 = 성공
#   1 = 오류
#   2 = 사용법 오류

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

. "$PROJECT_ROOT/core/registry.sh"

# ---------------------------------------------------------------------------
# 인수 파싱
# ---------------------------------------------------------------------------

SUBCOMMAND=""
PROJ_DIR=""
ARG2=""
JSON_OUTPUT=0
DRY_RUN=0
SPARSE_PATHS=""
DELETE_BRANCH=0

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            sparse) SPARSE_PATHS="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)          JSON_OUTPUT=1 ;;
        --dry-run)       DRY_RUN=1 ;;
        --sparse)        _next_flag="sparse" ;;
        --delete-branch) DELETE_BRANCH=1 ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            elif [ -z "$ARG2" ]; then
                ARG2="$_arg"
            fi
            ;;
    esac
done

if [ -z "$SUBCOMMAND" ]; then
    cat >&2 <<'EOF'
사용법: sh orchestrator/worktree-manager.sh <subcommand> [args] [options]

서브커맨드:
  create        <project_dir> <branch_name>  — 새 워크트리 생성
  remove        <worktree_path>              — 워크트리 제거
  list          <project_dir>               — 활성 워크트리 목록
  cleanup       <project_dir>               — 고아 워크트리 정리
  setup-agents  <project_dir> <count>       — 다중 에이전트용 워크트리 일괄 생성

옵션:
  --json              JSON 출력
  --dry-run           실제 변경 없이 미리보기
  --sparse "<paths>"  Sparse-checkout 경로 (공백 구분)
  --delete-branch     remove 시 브랜치 삭제
EOF
    exit 2
fi

# ---------------------------------------------------------------------------
# 공통 유틸리티
# ---------------------------------------------------------------------------

# _assert_git_repo: 디렉토리가 git 저장소인지 확인
_assert_git_repo() {
    _repo_dir="$1"
    if ! git -C "$_repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "Git 저장소가 아닙니다: $_repo_dir" >&2
        exit 1
    fi
}

# _assert_proj_dir: project_dir 인수 유효성 확인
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
    _assert_git_repo "$PROJ_DIR"
}

# _get_repo_root: project_dir 의 git 루트 반환
_get_repo_root() {
    git -C "$1" rev-parse --show-toplevel 2>/dev/null
}

# _ensure_gitignore_entry: .gitignore에 .claude/worktrees/ 항목 추가
_ensure_gitignore_entry() {
    _repo_root="$1"
    _gitignore="$_repo_root/.gitignore"
    _entry=".claude/worktrees/"

    if [ ! -f "$_gitignore" ]; then
        printf '%s\n' "$_entry" > "$_gitignore"
        echo "정보: .gitignore 생성 및 '$_entry' 추가" >&2
        return
    fi

    if ! grep -qxF "$_entry" "$_gitignore" 2>/dev/null; then
        printf '\n%s\n' "$_entry" >> "$_gitignore"
        echo "정보: .gitignore에 '$_entry' 추가" >&2
    fi
}

# _apply_sparse_checkout: 워크트리에 sparse-checkout 적용
_apply_sparse_checkout() {
    _wt_path="$1"
    _paths="$2"

    if [ -z "$_paths" ]; then
        return 0
    fi

    git -C "$_wt_path" sparse-checkout init --cone 2>/dev/null || \
        git -C "$_wt_path" sparse-checkout init 2>/dev/null || true

    # 각 경로를 줄바꿈으로 구분하여 sparse-checkout set
    # _paths는 공백 구분 문자열
    # shellcheck disable=SC2086
    git -C "$_wt_path" sparse-checkout set $_paths 2>/dev/null || {
        echo "경고: sparse-checkout 설정 실패 (git 버전이 지원하지 않을 수 있음)" >&2
    }
}

# _ts: ISO 타임스탬프
_ts() {
    date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date '+%Y-%m-%dT%H:%M:%SZ'
}

# _worktree_is_dirty: 워크트리가 dirty 상태인지 0(clean)/1(dirty) 반환
_worktree_is_dirty() {
    _wt="$1"
    if git -C "$_wt" diff --quiet 2>/dev/null && \
       git -C "$_wt" diff --cached --quiet 2>/dev/null; then
        return 1   # clean
    fi
    return 0       # dirty
}

# _worktree_status_str: "clean" 또는 "dirty"
_worktree_status_str() {
    if _worktree_is_dirty "$1"; then
        echo "dirty"
    else
        echo "clean"
    fi
}

# ---------------------------------------------------------------------------
# create 서브커맨드
# ---------------------------------------------------------------------------

_cmd_create() {
    _assert_proj_dir
    BRANCH_NAME="$ARG2"

    if [ -z "$BRANCH_NAME" ]; then
        echo "오류: branch_name 인수가 필요합니다." >&2
        echo "사용법: worktree-manager.sh create <project_dir> <branch_name> [--sparse \"<paths>\"]" >&2
        exit 2
    fi

    REPO_ROOT="$(_get_repo_root "$PROJ_DIR")"
    DIRNAME="$(basename "$REPO_ROOT")"
    PARENT_DIR="$(dirname "$REPO_ROOT")"
    WT_PATH="$PARENT_DIR/${DIRNAME}-${BRANCH_NAME}"

    echo "워크트리 생성: $WT_PATH" >&2
    echo "  저장소: $REPO_ROOT" >&2
    echo "  브랜치: $BRANCH_NAME" >&2

    if [ "$DRY_RUN" -eq 1 ]; then
        echo "[dry-run] git worktree add $WT_PATH $BRANCH_NAME" >&2
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            printf '{"worktree_path":"%s","branch":"%s","dry_run":true}\n' \
                "$WT_PATH" "$BRANCH_NAME"
        else
            echo "$WT_PATH"
        fi
        return 0
    fi

    # .gitignore 업데이트
    _ensure_gitignore_entry "$REPO_ROOT"

    # 브랜치가 이미 존재하는지 확인
    if git -C "$REPO_ROOT" show-ref --verify --quiet "refs/heads/$BRANCH_NAME" 2>/dev/null; then
        # 브랜치 이미 존재 → 해당 브랜치로 워크트리 체크아웃
        git -C "$REPO_ROOT" worktree add "$WT_PATH" "$BRANCH_NAME" >&2
    else
        # 브랜치 없음 → 새로 생성
        git -C "$REPO_ROOT" worktree add -b "$BRANCH_NAME" "$WT_PATH" >&2
    fi

    echo "정보: 워크트리 생성 완료" >&2

    # Sparse-checkout 적용
    if [ -n "$SPARSE_PATHS" ]; then
        _apply_sparse_checkout "$WT_PATH" "$SPARSE_PATHS"
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _sparse_json="null"
        if [ -n "$SPARSE_PATHS" ]; then
            # 경로를 JSON 배열로 변환
            _sparse_json="["
            _first=1
            for _sp in $SPARSE_PATHS; do
                if [ "$_first" -eq 1 ]; then
                    _sparse_json="${_sparse_json}\"${_sp}\""
                    _first=0
                else
                    _sparse_json="${_sparse_json},\"${_sp}\""
                fi
            done
            _sparse_json="${_sparse_json}]"
        fi
        printf '{"worktree_path":"%s","branch":"%s","repo_root":"%s","sparse_paths":%s,"created_at":"%s"}\n' \
            "$WT_PATH" "$BRANCH_NAME" "$REPO_ROOT" "$_sparse_json" "$(_ts)"
    else
        echo "$WT_PATH"
    fi
}

# ---------------------------------------------------------------------------
# remove 서브커맨드
# ---------------------------------------------------------------------------

_cmd_remove() {
    WT_PATH="$PROJ_DIR"  # remove의 첫 번째 인수는 worktree_path

    if [ -z "$WT_PATH" ]; then
        echo "오류: worktree_path 인수가 필요합니다." >&2
        echo "사용법: worktree-manager.sh remove <worktree_path> [--delete-branch]" >&2
        exit 2
    fi

    WT_PATH="$(cd "$WT_PATH" 2>/dev/null && pwd)" || {
        echo "오류: 워크트리 경로가 존재하지 않습니다: $PROJ_DIR" >&2
        exit 1
    }

    # git 저장소인지 확인
    if ! git -C "$WT_PATH" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "오류: Git 저장소가 아닙니다: $WT_PATH" >&2
        exit 1
    fi

    # 메인 저장소 루트 파악: --git-common-dir의 부모 디렉토리
    # (워크트리인 경우 common-dir = <main>/.git, 메인인 경우 .git)
    _common_dir="$(git -C "$WT_PATH" rev-parse --git-common-dir 2>/dev/null || echo "")"
    if [ -z "$_common_dir" ]; then
        echo "오류: git common-dir을 확인할 수 없습니다." >&2
        exit 1
    fi
    # 절대 경로로 변환
    if [ "${_common_dir#/}" = "$_common_dir" ]; then
        # 상대 경로인 경우 → WT_PATH 기준으로 변환
        _common_dir="$WT_PATH/$_common_dir"
    fi
    REPO_ROOT="$(dirname "$_common_dir")"

    # 브랜치 이름 가져오기 (삭제 전 — 워크트리가 아직 존재할 때)
    BRANCH_NAME=""
    if [ "$DELETE_BRANCH" -eq 1 ]; then
        BRANCH_NAME="$(git -C "$WT_PATH" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")"
    fi

    echo "워크트리 제거: $WT_PATH" >&2

    if [ "$DRY_RUN" -eq 1 ]; then
        echo "[dry-run] git worktree remove $WT_PATH" >&2
        if [ "$DELETE_BRANCH" -eq 1 ] && [ -n "$BRANCH_NAME" ]; then
            echo "[dry-run] git branch -d $BRANCH_NAME" >&2
        fi
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            printf '{"worktree_path":"%s","branch":"%s","delete_branch":%s,"dry_run":true}\n' \
                "$WT_PATH" "${BRANCH_NAME:-}" \
                "$([ "$DELETE_BRANCH" -eq 1 ] && echo true || echo false)"
        fi
        return 0
    fi

    # 워크트리 제거 시도
    git -C "$REPO_ROOT" worktree remove "$WT_PATH" 2>/dev/null || \
        git -C "$REPO_ROOT" worktree remove --force "$WT_PATH" 2>/dev/null || {
        echo "오류: 워크트리 제거 실패: $WT_PATH" >&2
        exit 1
    }

    echo "정보: 워크트리 제거 완료" >&2

    # 브랜치 삭제 (요청 시)
    if [ "$DELETE_BRANCH" -eq 1 ] && [ -n "$BRANCH_NAME" ] && [ "$BRANCH_NAME" != "HEAD" ]; then
        git -C "$REPO_ROOT" branch -d "$BRANCH_NAME" >/dev/null 2>&1 || \
            git -C "$REPO_ROOT" branch -D "$BRANCH_NAME" >/dev/null 2>&1 || {
            echo "경고: 브랜치 삭제 실패 (merge되지 않은 커밋이 있을 수 있음): $BRANCH_NAME" >&2
        }
        echo "정보: 브랜치 삭제: $BRANCH_NAME" >&2
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"worktree_path":"%s","branch":"%s","delete_branch":%s,"removed_at":"%s"}\n' \
            "$WT_PATH" "${BRANCH_NAME:-}" \
            "$([ "$DELETE_BRANCH" -eq 1 ] && echo true || echo false)" \
            "$(_ts)"
    else
        echo "제거됨: $WT_PATH"
    fi
}

# ---------------------------------------------------------------------------
# list 서브커맨드
# ---------------------------------------------------------------------------

_cmd_list() {
    _assert_proj_dir
    REPO_ROOT="$(_get_repo_root "$PROJ_DIR")"

    # git worktree list 출력 파싱
    # 형식: <path> <commit> [<branch>]
    _wt_raw="$(git -C "$REPO_ROOT" worktree list --porcelain 2>/dev/null)"

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _json_arr="["
        _first_entry=1

        _cur_path=""
        _cur_branch=""
        _cur_head=""

        # porcelain 형식 파싱
        while IFS= read -r _line; do
            case "$_line" in
                worktree\ *)
                    # 이전 항목 출력
                    if [ -n "$_cur_path" ]; then
                        _status="unknown"
                        if [ -d "$_cur_path" ]; then
                            _status="$(_worktree_status_str "$_cur_path")"
                        fi
                        if [ "$_first_entry" -eq 0 ]; then
                            _json_arr="${_json_arr},"
                        fi
                        _json_arr="${_json_arr}{\"path\":\"${_cur_path}\",\"branch\":\"${_cur_branch}\",\"head\":\"${_cur_head}\",\"status\":\"${_status}\"}"
                        _first_entry=0
                    fi
                    _cur_path="${_line#worktree }"
                    _cur_branch=""
                    _cur_head=""
                    ;;
                HEAD\ *)
                    _cur_head="${_line#HEAD }"
                    ;;
                branch\ *)
                    _cur_branch="${_line#branch refs/heads/}"
                    ;;
                detached)
                    _cur_branch="(detached)"
                    ;;
            esac
        done <<EOF
$_wt_raw
EOF

        # 마지막 항목
        if [ -n "$_cur_path" ]; then
            _status="unknown"
            if [ -d "$_cur_path" ]; then
                _status="$(_worktree_status_str "$_cur_path")"
            fi
            if [ "$_first_entry" -eq 0 ]; then
                _json_arr="${_json_arr},"
            fi
            _json_arr="${_json_arr}{\"path\":\"${_cur_path}\",\"branch\":\"${_cur_branch}\",\"head\":\"${_cur_head}\",\"status\":\"${_status}\"}"
        fi

        _json_arr="${_json_arr}]"
        printf '{"repo_root":"%s","worktrees":%s}\n' "$REPO_ROOT" "$_json_arr"
    else
        # 텍스트 출력
        printf '%-50s %-30s %s\n' "경로" "브랜치" "상태"
        printf '%s\n' "--------------------------------------------------------------------------------"

        _cur_path=""
        _cur_branch=""

        while IFS= read -r _line; do
            case "$_line" in
                worktree\ *)
                    if [ -n "$_cur_path" ]; then
                        _status="unknown"
                        if [ -d "$_cur_path" ]; then
                            _status="$(_worktree_status_str "$_cur_path")"
                        fi
                        printf '%-50s %-30s %s\n' "$_cur_path" "${_cur_branch:-(없음)}" "$_status"
                    fi
                    _cur_path="${_line#worktree }"
                    _cur_branch=""
                    ;;
                branch\ *)
                    _cur_branch="${_line#branch refs/heads/}"
                    ;;
                detached)
                    _cur_branch="(detached)"
                    ;;
            esac
        done <<EOF
$_wt_raw
EOF

        if [ -n "$_cur_path" ]; then
            _status="unknown"
            if [ -d "$_cur_path" ]; then
                _status="$(_worktree_status_str "$_cur_path")"
            fi
            printf '%-50s %-30s %s\n' "$_cur_path" "${_cur_branch:-(없음)}" "$_status"
        fi
    fi
}

# ---------------------------------------------------------------------------
# cleanup 서브커맨드
# ---------------------------------------------------------------------------

_cmd_cleanup() {
    _assert_proj_dir
    REPO_ROOT="$(_get_repo_root "$PROJ_DIR")"

    echo "고아 워크트리 정리 시작: $REPO_ROOT" >&2

    # 1단계: git worktree prune으로 오래된 메타데이터 제거
    if [ "$DRY_RUN" -eq 1 ]; then
        echo "[dry-run] git worktree prune --dry-run" >&2
        _prune_output="$(git -C "$REPO_ROOT" worktree prune --dry-run 2>&1 || true)"
    else
        _prune_output="$(git -C "$REPO_ROOT" worktree prune 2>&1 || true)"
    fi

    if [ -n "$_prune_output" ]; then
        echo "정보: prune 결과:" >&2
        echo "$_prune_output" >&2
    fi

    # 2단계: 실제 디렉토리가 없는 워크트리 탐지
    _removed_list=""
    _removed_count=0
    _wt_raw="$(git -C "$REPO_ROOT" worktree list --porcelain 2>/dev/null)"
    _main_wt="$REPO_ROOT"

    _cur_path=""
    while IFS= read -r _line; do
        case "$_line" in
            worktree\ *)
                if [ -n "$_cur_path" ] && [ "$_cur_path" != "$_main_wt" ]; then
                    if [ ! -d "$_cur_path" ]; then
                        echo "고아 워크트리 감지: $_cur_path" >&2
                        if [ "$DRY_RUN" -eq 0 ]; then
                            git -C "$REPO_ROOT" worktree remove --force "$_cur_path" 2>/dev/null || true
                        else
                            echo "[dry-run] git worktree remove --force $_cur_path" >&2
                        fi
                        _removed_list="${_removed_list}${_cur_path} "
                        _removed_count=$((_removed_count + 1))
                    fi
                fi
                _cur_path="${_line#worktree }"
                ;;
        esac
    done <<EOF
$_wt_raw
EOF

    # 마지막 항목
    if [ -n "$_cur_path" ] && [ "$_cur_path" != "$_main_wt" ]; then
        if [ ! -d "$_cur_path" ]; then
            echo "고아 워크트리 감지: $_cur_path" >&2
            if [ "$DRY_RUN" -eq 0 ]; then
                git -C "$REPO_ROOT" worktree remove --force "$_cur_path" 2>/dev/null || true
            else
                echo "[dry-run] git worktree remove --force $_cur_path" >&2
            fi
            _removed_list="${_removed_list}${_cur_path} "
            _removed_count=$((_removed_count + 1))
        fi
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        # 제거된 목록을 JSON 배열로 변환
        _rem_arr="["
        _rfirst=1
        for _rp in $_removed_list; do
            if [ "$_rfirst" -eq 1 ]; then
                _rem_arr="${_rem_arr}\"${_rp}\""
                _rfirst=0
            else
                _rem_arr="${_rem_arr},\"${_rp}\""
            fi
        done
        _rem_arr="${_rem_arr}]"
        printf '{"repo_root":"%s","removed_count":%d,"removed":%s,"dry_run":%s,"pruned_at":"%s"}\n' \
            "$REPO_ROOT" "$_removed_count" "$_rem_arr" \
            "$([ "$DRY_RUN" -eq 1 ] && echo true || echo false)" \
            "$(_ts)"
    else
        if [ "$_removed_count" -gt 0 ]; then
            echo "제거된 고아 워크트리: $_removed_count 개"
        else
            echo "정리할 고아 워크트리 없음"
        fi
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "(dry-run 모드 — 실제 변경 없음)"
        fi
    fi
}

# ---------------------------------------------------------------------------
# setup-agents 서브커맨드
# ---------------------------------------------------------------------------

_cmd_setup_agents() {
    _assert_proj_dir
    AGENT_COUNT="$ARG2"

    if [ -z "$AGENT_COUNT" ]; then
        echo "오류: count 인수가 필요합니다." >&2
        echo "사용법: worktree-manager.sh setup-agents <project_dir> <count> [--sparse \"<paths>\"]" >&2
        exit 2
    fi

    # 숫자 유효성 확인
    case "$AGENT_COUNT" in
        ''|*[!0-9]*)
            echo "오류: count는 양의 정수여야 합니다: $AGENT_COUNT" >&2
            exit 2
            ;;
    esac

    if [ "$AGENT_COUNT" -lt 1 ] || [ "$AGENT_COUNT" -gt 20 ]; then
        echo "오류: count는 1~20 사이여야 합니다: $AGENT_COUNT" >&2
        exit 2
    fi

    REPO_ROOT="$(_get_repo_root "$PROJ_DIR")"
    DIRNAME="$(basename "$REPO_ROOT")"
    PARENT_DIR="$(dirname "$REPO_ROOT")"

    echo "에이전트 워크트리 ${AGENT_COUNT}개 생성 시작" >&2
    echo "  저장소: $REPO_ROOT" >&2

    _created_list=""
    _created_count=0
    _failed_count=0
    # 타임스탬프 + 랜덤 4자리로 충돌 방지
    _rnd="$(od -An -N2 -tu2 /dev/urandom 2>/dev/null | tr -d ' ' | cut -c1-4)"
    _rnd="${_rnd:-$(( (RANDOM % 9000) + 1000 ))}"
    _ts_suffix="$(date '+%Y%m%d%H%M%S')${_rnd}"

    _i=1
    while [ "$_i" -le "$AGENT_COUNT" ]; do
        _branch="agent-${_ts_suffix}-${_i}"
        _wt_path="$PARENT_DIR/${DIRNAME}-${_branch}"

        echo "  [${_i}/${AGENT_COUNT}] 브랜치: $_branch" >&2

        if [ "$DRY_RUN" -eq 1 ]; then
            echo "  [dry-run] git worktree add -b $_branch $_wt_path" >&2
            _created_list="${_created_list}${_wt_path} "
            _created_count=$((_created_count + 1))
        else
            # .gitignore 업데이트 (첫 번째에만)
            if [ "$_i" -eq 1 ]; then
                _ensure_gitignore_entry "$REPO_ROOT"
            fi

            if git -C "$REPO_ROOT" worktree add -b "$_branch" "$_wt_path" >/dev/null 2>&1; then
                echo "  생성 완료: $_wt_path" >&2

                # Sparse-checkout 적용
                if [ -n "$SPARSE_PATHS" ]; then
                    _apply_sparse_checkout "$_wt_path" "$SPARSE_PATHS"
                fi

                _created_list="${_created_list}${_wt_path} "
                _created_count=$((_created_count + 1))
            else
                echo "  경고: 워크트리 생성 실패 [${_i}]: $_wt_path" >&2
                _failed_count=$((_failed_count + 1))
            fi
        fi

        _i=$((_i + 1))
    done

    echo "완료: ${_created_count}개 생성${_failed_count:+, ${_failed_count}개 실패}" >&2

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        # 생성된 경로를 JSON 배열로 변환
        _arr="["
        _afirst=1
        for _wp in $_created_list; do
            if [ "$_afirst" -eq 1 ]; then
                _arr="${_arr}\"${_wp}\""
                _afirst=0
            else
                _arr="${_arr},\"${_wp}\""
            fi
        done
        _arr="${_arr}]"
        _sparse_json="null"
        if [ -n "$SPARSE_PATHS" ]; then
            _sparse_json="["
            _sfirst=1
            for _sp in $SPARSE_PATHS; do
                if [ "$_sfirst" -eq 1 ]; then
                    _sparse_json="${_sparse_json}\"${_sp}\""
                    _sfirst=0
                else
                    _sparse_json="${_sparse_json},\"${_sp}\""
                fi
            done
            _sparse_json="${_sparse_json}]"
        fi
        printf '{"repo_root":"%s","requested":%d,"created":%d,"failed":%d,"worktrees":%s,"sparse_paths":%s,"dry_run":%s,"created_at":"%s"}\n' \
            "$REPO_ROOT" "$AGENT_COUNT" "$_created_count" "$_failed_count" \
            "$_arr" "$_sparse_json" \
            "$([ "$DRY_RUN" -eq 1 ] && echo true || echo false)" \
            "$(_ts)"
    else
        # 경로 목록 출력 (한 줄씩)
        for _wp in $_created_list; do
            echo "$_wp"
        done
    fi
}

# ---------------------------------------------------------------------------
# 서브커맨드 디스패치
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    create)
        _cmd_create
        ;;
    remove)
        _cmd_remove
        ;;
    list)
        _cmd_list
        ;;
    cleanup)
        _cmd_cleanup
        ;;
    setup-agents)
        _cmd_setup_agents
        ;;
    *)
        echo "오류: 알 수 없는 서브커맨드: $SUBCOMMAND" >&2
        echo "사용 가능한 서브커맨드: create, remove, list, cleanup, setup-agents" >&2
        exit 2
        ;;
esac
