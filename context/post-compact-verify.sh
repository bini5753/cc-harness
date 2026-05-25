#!/bin/sh
# context/post-compact-verify.sh — Post-compaction context integrity verifier
# POSIX-compatible.
#
# Usage: sh context/post-compact-verify.sh <project_dir> [--json]
#
# Reads .claude/.harness-compact-state.json (saved by compact-manager.sh pre-compact)
# and verifies that critical context items were preserved after compaction.
#
# Output: JSON { status: "pass"|"warn"|"fail", checks: [...], missing: [...] }
#
# Exit codes:
#   0 = pass or warn
#   1 = fail (critical state file not found)
#   2 = usage error

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

PROJ_DIR=""
JSON_OUTPUT=0

for _arg in "$@"; do
    case "$_arg" in
        --json) JSON_OUTPUT=1 ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$PROJ_DIR" ]; then
                PROJ_DIR="$_arg"
            else
                echo "예상치 못한 인수: $_arg" >&2
                exit 2
            fi
            ;;
    esac
done

if [ -z "$PROJ_DIR" ]; then
    echo "사용법: post-compact-verify.sh <project_dir> [--json]" >&2
    exit 2
fi

if [ ! -d "$PROJ_DIR" ]; then
    echo "오류: 프로젝트 디렉토리를 찾을 수 없음: $PROJ_DIR" >&2
    exit 1
fi

PROJ_DIR="$(cd "$PROJ_DIR" && pwd)"

# ---------------------------------------------------------------------------
# State file
# ---------------------------------------------------------------------------

STATE_FILE="$PROJ_DIR/.claude/.harness-compact-state.json"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Count files matching glob in a directory
_count_files() {
    _count=0
    if [ ! -d "$1" ]; then
        echo "0"
        return
    fi
    for _f in "$1"/$2; do
        [ -f "$_f" ] && _count=$((_count + 1))
    done
    echo "$_count"
}

# ---------------------------------------------------------------------------
# Fail fast: state file must exist
# ---------------------------------------------------------------------------

if [ ! -f "$STATE_FILE" ]; then
    _result="{\"status\":\"fail\",\"checks\":[],\"missing\":[\"compact-state 파일을 찾을 수 없음: .claude/.harness-compact-state.json\"]}"

    if [ "$JSON_OUTPUT" = "1" ]; then
        printf '%s\n' "$_result"
    else
        echo "검증 실패: 컴팩션 전 상태 파일 없음" >&2
        echo "  $STATE_FILE" >&2
    fi
    exit 1
fi

# ---------------------------------------------------------------------------
# Load saved state
# ---------------------------------------------------------------------------

_saved_rules_count="$(python3 -c "
import json
try:
    with open('$STATE_FILE') as fh:
        d = json.load(fh)
    print(d.get('rules_file_count', 0))
except:
    print(0)
" 2>/dev/null || echo "0")"

_saved_critical_rules="$(python3 -c "
import json
try:
    with open('$STATE_FILE') as fh:
        d = json.load(fh)
    rules = d.get('critical_rules_first5', [])
    import sys
    json.dump(rules, sys.stdout, ensure_ascii=False)
except:
    print('[]')
" 2>/dev/null || echo "[]")"

_saved_ts="$(python3 -c "
import json
try:
    with open('$STATE_FILE') as fh:
        d = json.load(fh)
    print(d.get('timestamp', 'unknown'))
except:
    print('unknown')
" 2>/dev/null || echo "unknown")"

# ---------------------------------------------------------------------------
# Verification checks
# ---------------------------------------------------------------------------

# Accumulate results as newline-separated triples: STATUS|NAME|MESSAGE
CHECKS=""
MISSING=""
PASS_COUNT=0
WARN_COUNT=0

_add_check() {
    # $1=status $2=name $3=message
    CHECKS="${CHECKS}${1}|${2}|${3}
"
    case "$1" in
        pass) PASS_COUNT=$((PASS_COUNT + 1)) ;;
        warn) WARN_COUNT=$((WARN_COUNT + 1)) ;;
    esac
}

_add_missing() {
    MISSING="${MISSING}${1}
"
}

# ---------------------------------------------------------------------------
# Check 1: CLAUDE.md exists
# ---------------------------------------------------------------------------

CLAUDE_MD_FILE="$PROJ_DIR/CLAUDE.md"
if [ -f "$CLAUDE_MD_FILE" ]; then
    # Check that first 5 lines match saved state
    _current_first5="$(python3 -c "
lines = []
try:
    with open('$CLAUDE_MD_FILE') as fh:
        for i, line in enumerate(fh):
            if i >= 5:
                break
            lines.append(line.rstrip('\n'))
except:
    pass
import json, sys
json.dump(lines, sys.stdout, ensure_ascii=False)
" 2>/dev/null || echo "[]")"

    _lines_match="$(python3 -c "
import json
saved = $_saved_critical_rules
current = $_current_first5
print('true' if saved == current else 'false')
" 2>/dev/null || echo "false")"

    if [ "$_lines_match" = "true" ]; then
        _add_check "pass" "CLAUDE.md 핵심 규칙" "첫 5줄 일치 확인됨"
    else
        _add_check "warn" "CLAUDE.md 핵심 규칙" "첫 5줄이 컴팩션 전과 다름 (수정되었거나 재로드 필요)"
        _add_missing "CLAUDE.md 핵심 규칙 변경 감지"
    fi
else
    _add_check "warn" "CLAUDE.md" "파일을 찾을 수 없음: $CLAUDE_MD_FILE"
    _add_missing "CLAUDE.md 파일 없음"
fi

# ---------------------------------------------------------------------------
# Check 2: .claude/rules/ file count
# ---------------------------------------------------------------------------

_current_rules_count="$(_count_files "$PROJ_DIR/.claude/rules" "*.md")"

if [ "$_saved_rules_count" -eq 0 ] && [ "$_current_rules_count" -eq 0 ]; then
    _add_check "pass" ".claude/rules/" "규칙 파일 없음 (저장 시와 동일)"
elif [ "$_current_rules_count" -ge "$_saved_rules_count" ]; then
    _add_check "pass" ".claude/rules/" "${_current_rules_count}개 파일 존재 (저장 시: ${_saved_rules_count}개)"
else
    _diff=$((_saved_rules_count - _current_rules_count))
    _add_check "warn" ".claude/rules/" "${_diff}개 규칙 파일 감소 (저장 시: ${_saved_rules_count}개 → 현재: ${_current_rules_count}개)"
    _add_missing "${_diff}개 rules/*.md 파일 감소"
fi

# ---------------------------------------------------------------------------
# Check 3: State file freshness (warn if older than 1 hour)
# ---------------------------------------------------------------------------

_age_ok="$(python3 -c "
from datetime import datetime, timezone
try:
    ts = '$_saved_ts'
    if ts == 'unknown':
        print('warn')
    else:
        # Parse ISO 8601 UTC timestamp
        ts_clean = ts.replace('Z', '+00:00') if ts.endswith('Z') else ts
        try:
            from datetime import datetime, timezone
            dt = datetime.fromisoformat(ts_clean)
        except ValueError:
            # Python < 3.7 fallback
            import time
            dt = datetime(*time.strptime(ts[:19], '%Y-%m-%dT%H:%M:%S')[:6], tzinfo=timezone.utc)
        now = datetime.now(timezone.utc)
        age_seconds = (now - dt).total_seconds()
        print('ok' if age_seconds < 3600 else 'stale')
except Exception as e:
    print('warn')
" 2>/dev/null || echo "warn")"

if [ "$_age_ok" = "ok" ]; then
    _add_check "pass" "상태 파일 신선도" "컴팩션 전 상태가 1시간 이내 저장됨 ($_saved_ts)"
elif [ "$_age_ok" = "stale" ]; then
    _add_check "warn" "상태 파일 신선도" "컴팩션 전 상태가 1시간 이상 경과 ($_saved_ts)"
    _add_missing "상태 파일이 오래됨 — pre-compact 재실행 권장"
else
    _add_check "warn" "상태 파일 신선도" "타임스탬프 확인 불가 ($_saved_ts)"
fi

# ---------------------------------------------------------------------------
# Determine overall status
# ---------------------------------------------------------------------------

OVERALL_STATUS="pass"
if [ "$WARN_COUNT" -gt 0 ]; then
    OVERALL_STATUS="warn"
fi

# ---------------------------------------------------------------------------
# Build output JSON
# ---------------------------------------------------------------------------

_checks_json="$(printf '%s' "$CHECKS" | python3 -c "
import sys, json
checks = []
for line in sys.stdin:
    line = line.rstrip('\n')
    if not line:
        continue
    parts = line.split('|', 2)
    if len(parts) == 3:
        checks.append({'status': parts[0], 'name': parts[1], 'message': parts[2]})
json.dump(checks, sys.stdout, ensure_ascii=False)
" 2>/dev/null || echo "[]")"

_missing_json="$(printf '%s' "$MISSING" | python3 -c "
import sys, json
items = [l.rstrip('\n') for l in sys.stdin if l.strip()]
json.dump(items, sys.stdout, ensure_ascii=False)
" 2>/dev/null || echo "[]")"

_result_json="{\"status\":\"$OVERALL_STATUS\",\"checks\":$_checks_json,\"missing\":$_missing_json,\"saved_timestamp\":\"$_saved_ts\"}"

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ "$JSON_OUTPUT" = "1" ]; then
    printf '%s\n' "$_result_json"
else
    echo ""
    echo "컴팩션 후 검증 결과: $OVERALL_STATUS"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Print checks
    printf '%s' "$CHECKS" | while IFS='|' read -r _s _n _m; do
        [ -z "$_s" ] && continue
        case "$_s" in
            pass) _icon="OK" ;;
            warn) _icon="경고" ;;
            fail) _icon="실패" ;;
            *)    _icon="?" ;;
        esac
        printf '  [%s] %s: %s\n' "$_icon" "$_n" "$_m"
    done

    if [ -n "$MISSING" ]; then
        echo ""
        echo "  누락 또는 변경 항목:"
        printf '%s' "$MISSING" | while IFS= read -r _item; do
            [ -z "$_item" ] && continue
            printf '    - %s\n' "$_item"
        done
    fi

    echo ""
    printf '  저장 시각: %s\n' "$_saved_ts"
    echo ""
fi

# Exit code based on status
case "$OVERALL_STATUS" in
    pass) exit 0 ;;
    warn) exit 0 ;;
    fail) exit 1 ;;
    *)    exit 1 ;;
esac
