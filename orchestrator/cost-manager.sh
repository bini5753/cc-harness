#!/bin/sh
# orchestrator/cost-manager.sh — 비용 추적, 모델 라우팅 최적화, 일일 한도 경고 관리
# POSIX-compatible. Sources core/registry.sh.
#
# Usage: sh orchestrator/cost-manager.sh <subcommand> <project_id> [options]
#
# 서브커맨드:
#   analyze        <project_id>              — 비용 분석 (메트릭 집계)
#   routing        <project_id>              — 모델 라우팅 최적화 권고
#   daily-check    <project_id>              — 일일 비용 한도 확인
#   set-limit      <project_id> <daily_usd>  — 일일 한도 설정
#   effort-recommend <project_id>            — effort 레벨 권고
#
# Options:
#   --json               JSON 출력
#   --days <N>           분석 기간 (default: 30, analyze 전용)
#   --model <opus|sonnet|haiku>  모델 필터 (analyze 전용)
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
# 모델 가격 상수 (USD per 1M tokens)
# ---------------------------------------------------------------------------
OPUS_INPUT=15.00
OPUS_OUTPUT=75.00
SONNET_INPUT=3.00
SONNET_OUTPUT=15.00
HAIKU_INPUT=0.80
HAIKU_OUTPUT=4.00

# ---------------------------------------------------------------------------
# 인수 파싱
# ---------------------------------------------------------------------------

SUBCOMMAND=""
PROJECT_ID=""
DAILY_USD=""
JSON_OUTPUT=0
DAYS_OPT=30
MODEL_FILTER=""

_next_flag=""
for _arg in "$@"; do
    if [ -n "$_next_flag" ]; then
        case "$_next_flag" in
            days)  DAYS_OPT="$_arg" ;;
            model) MODEL_FILTER="$_arg" ;;
        esac
        _next_flag=""
        continue
    fi
    case "$_arg" in
        --json)   JSON_OUTPUT=1 ;;
        --days)   _next_flag="days" ;;
        --model)  _next_flag="model" ;;
        -*)
            echo "알 수 없는 플래그: $_arg" >&2
            exit 2
            ;;
        *)
            if [ -z "$SUBCOMMAND" ]; then
                SUBCOMMAND="$_arg"
            elif [ -z "$PROJECT_ID" ]; then
                PROJECT_ID="$_arg"
            elif [ -z "$DAILY_USD" ]; then
                DAILY_USD="$_arg"
            fi
            ;;
    esac
done

if [ -z "$SUBCOMMAND" ]; then
    cat >&2 <<'EOF'
사용법: sh orchestrator/cost-manager.sh <subcommand> <project_id> [options]

서브커맨드:
  analyze        <project_id>              — 비용 분석 (메트릭 집계)
  routing        <project_id>              — 모델 라우팅 최적화 권고
  daily-check    <project_id>              — 일일 비용 한도 확인
  set-limit      <project_id> <daily_usd>  — 일일 한도 설정
  effort-recommend <project_id>            — effort 레벨 권고

옵션:
  --json               JSON 출력
  --days <N>           분석 기간 (default: 30, analyze 전용)
  --model <opus|sonnet|haiku>  모델 필터 (analyze 전용)
EOF
    exit 2
fi

if [ -z "$PROJECT_ID" ]; then
    echo "오류: project_id 인수가 필요합니다." >&2
    exit 2
fi

# ---------------------------------------------------------------------------
# 공통 유틸리티
# ---------------------------------------------------------------------------

# _metrics_dir: 프로젝트의 메트릭 디렉토리 경로
_metrics_dir() {
    echo "$HARNESS_REGISTRY_DIR/metrics/$PROJECT_ID"
}

# _config_file: 프로젝트별 cost-manager 설정 파일 경로
_config_file() {
    echo "$HARNESS_REGISTRY_DIR/projects/${PROJECT_ID}/cost-config.json"
}

# _ensure_config_dir: 설정 디렉토리 생성
_ensure_config_dir() {
    mkdir -p "$HARNESS_REGISTRY_DIR/projects/$PROJECT_ID"
}

# _read_daily_limit: 일일 한도 읽기 (없으면 0 반환)
_read_daily_limit() {
    _cf="$(_config_file)"
    if [ -f "$_cf" ]; then
        jq -r '.daily_limit_usd // 0' "$_cf" 2>/dev/null || echo "0"
    else
        echo "0"
    fi
}

# _today: YYYY-MM-DD 형식 오늘 날짜
_today() {
    date -u +"%Y-%m-%d" 2>/dev/null || \
        python3 -c "from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime('%Y-%m-%d'))"
}

# _days_ago: N일 전 날짜 (YYYY-MM-DD)
_days_ago() {
    _n="$1"
    python3 -c "
from datetime import datetime, timedelta, timezone
d = datetime.now(timezone.utc) - timedelta(days=$_n)
print(d.strftime('%Y-%m-%d'))
"
}

# _collect_jsonl_files: 지정 기간의 JSONL 파일 목록 (공백 구분)
_collect_jsonl_files() {
    _since_date="$1"  # YYYY-MM-DD
    _mdir="$(_metrics_dir)"
    if [ ! -d "$_mdir" ]; then
        return 0
    fi
    # 날짜 기반 파일명 필터링
    for _f in "$_mdir"/*.jsonl; do
        [ -f "$_f" ] || continue
        _fname="$(basename "$_f" .jsonl)"
        # 파일명이 YYYY-MM-DD 형식이고 since_date 이후인지 확인
        if [ "$_fname" \>= "$_since_date" ] 2>/dev/null || \
           python3 -c "import sys; sys.exit(0 if '$_fname' >= '$_since_date' else 1)" 2>/dev/null; then
            printf '%s\n' "$_f"
        fi
    done
}

# _aggregate_costs: JSONL 파일들에서 비용 집계 (python3 사용)
# 인수: since_date [model_filter]
_aggregate_costs() {
    _since="$1"
    _mfilt="${2:-}"
    _mdir="$(_metrics_dir)"

    python3 - "$_mdir" "$_since" "$_mfilt" <<'PYEOF'
import json, os, sys
from datetime import datetime, timezone
from collections import defaultdict

mdir = sys.argv[1]
since = sys.argv[2]
mfilt = sys.argv[3] if len(sys.argv) > 3 else ""

total_usd = 0.0
by_model = defaultdict(float)
sessions = []
auto_mode_overhead = 0.0
records = []

if not os.path.isdir(mdir):
    print(json.dumps({
        "total_usd": 0.0, "sessions": 0, "avg_per_session": 0.0,
        "by_model": {}, "auto_mode_overhead_usd": 0.0, "records": []
    }))
    sys.exit(0)

for fname in sorted(os.listdir(mdir)):
    if not fname.endswith(".jsonl"):
        continue
    date_str = fname[:-6]
    if date_str < since:
        continue
    fpath = os.path.join(mdir, fname)
    with open(fpath, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                continue
            model = rec.get("cost", {}).get("model", "unknown")
            if mfilt and model != mfilt:
                continue
            cost_usd = float(rec.get("cost", {}).get("total_usd", 0))
            total_usd += cost_usd
            by_model[model] += cost_usd
            sessions.append(cost_usd)
            # Auto Mode overhead: classifier_overhead_tokens * sonnet input price / 1M
            am_tokens = rec.get("auto_mode", {}).get("classifier_overhead_tokens", 0)
            # estimate overhead as sonnet input price
            auto_mode_overhead += am_tokens * 3.0 / 1_000_000
            records.append({
                "timestamp": rec.get("timestamp", ""),
                "model": model,
                "cost_usd": cost_usd,
                "input_tokens": rec.get("cost", {}).get("input_tokens", 0),
                "output_tokens": rec.get("cost", {}).get("output_tokens", 0),
                "auto_mode_enabled": rec.get("auto_mode", {}).get("enabled", False),
            })

avg = total_usd / len(sessions) if sessions else 0.0

print(json.dumps({
    "total_usd": round(total_usd, 4),
    "sessions": len(sessions),
    "avg_per_session": round(avg, 4),
    "by_model": {k: round(v, 4) for k, v in by_model.items()},
    "auto_mode_overhead_usd": round(auto_mode_overhead, 4),
    "records": records,
}))
PYEOF
}

# _compute_trend: 지난 7일 vs 이전 7일 비교
_compute_trend() {
    _mdir="$(_metrics_dir)"
    python3 - "$_mdir" <<'PYEOF'
import json, os, sys
from datetime import datetime, timedelta, timezone
from collections import defaultdict

mdir = sys.argv[1]
now = datetime.now(timezone.utc)
today = now.strftime("%Y-%m-%d")
d7 = (now - timedelta(days=7)).strftime("%Y-%m-%d")
d14 = (now - timedelta(days=14)).strftime("%Y-%m-%d")

def sum_period(since, until):
    total = 0.0
    if not os.path.isdir(mdir):
        return total
    for fname in os.listdir(mdir):
        if not fname.endswith(".jsonl"):
            continue
        date_str = fname[:-6]
        if date_str < since or date_str > until:
            continue
        with open(os.path.join(mdir, fname), encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    rec = json.loads(line)
                    total += float(rec.get("cost", {}).get("total_usd", 0))
                except Exception:
                    pass
    return total

last7 = sum_period(d7, today)
prev7 = sum_period(d14, d7)
if prev7 > 0:
    change_pct = round((last7 - prev7) / prev7 * 100, 1)
else:
    change_pct = None

print(json.dumps({
    "last_7_days_usd": round(last7, 4),
    "prev_7_days_usd": round(prev7, 4),
    "change_pct": change_pct,
}))
PYEOF
}

# _today_cost: 오늘 하루 비용 합계
_today_cost() {
    _mdir="$(_metrics_dir)"
    _today_str="$(_today)"
    _jf="$_mdir/${_today_str}.jsonl"
    if [ ! -f "$_jf" ]; then
        echo "0"
        return
    fi
    python3 - "$_jf" <<'PYEOF'
import json, sys
total = 0.0
with open(sys.argv[1], encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
            total += float(rec.get("cost", {}).get("total_usd", 0))
        except Exception:
            pass
print(round(total, 4))
PYEOF
}

# _model_usage_distribution: 모델별 세션 수 및 비용 분포 계산
_model_usage_distribution() {
    _mdir="$(_metrics_dir)"
    _since="$1"
    python3 - "$_mdir" "$_since" <<'PYEOF'
import json, os, sys
from collections import defaultdict

mdir = sys.argv[1]
since = sys.argv[2]

model_sessions = defaultdict(int)
model_cost = defaultdict(float)
total_sessions = 0

if not os.path.isdir(mdir):
    print(json.dumps({"distribution": {}, "total_sessions": 0}))
    sys.exit(0)

for fname in os.listdir(mdir):
    if not fname.endswith(".jsonl"):
        continue
    if fname[:-6] < since:
        continue
    with open(os.path.join(mdir, fname), encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
                model = rec.get("cost", {}).get("model", "unknown")
                cost = float(rec.get("cost", {}).get("total_usd", 0))
                model_sessions[model] += 1
                model_cost[model] += cost
                total_sessions += 1
            except Exception:
                pass

dist = {}
for m in model_sessions:
    pct = round(model_sessions[m] / total_sessions * 100, 1) if total_sessions > 0 else 0
    dist[m] = {
        "sessions": model_sessions[m],
        "pct": pct,
        "total_usd": round(model_cost[m], 4),
    }

print(json.dumps({"distribution": dist, "total_sessions": total_sessions}))
PYEOF
}

# _estimate_routing_savings: 권장 라우팅 적용 시 절감액 계산
_estimate_routing_savings() {
    _dist_json="$1"
    python3 - "$_dist_json" <<'PYEOF'
import json, sys

dist_json = sys.argv[1]
data = json.loads(dist_json)
dist = data.get("distribution", {})
total_sessions = data.get("total_sessions", 0)

# 현재 비용 합계
current_total = sum(v["total_usd"] for v in dist.values())

# 권장: opus 세션의 60%를 sonnet으로, sonnet 세션의 30%를 haiku로
# opus avg session cost ≈ $0.045 per 1k tokens; ratio 약 5:1 vs sonnet
OPUS_AVG = 0.45    # 세션당 평균 $0.45 가정
SONNET_AVG = 0.09  # 세션당 평균 $0.09
HAIKU_AVG = 0.02   # 세션당 평균 $0.02

opus_sessions = dist.get("opus", {}).get("sessions", 0)
sonnet_sessions = dist.get("sonnet", {}).get("sessions", 0)
haiku_sessions = dist.get("haiku", {}).get("sessions", 0)
unknown_sessions = dist.get("unknown", {}).get("sessions", 0)

# 권장 라우팅 시 절감 추정
# opus 세션 중 일반 코딩(약 40%)은 sonnet으로 이동 가능
opus_to_sonnet = int(opus_sessions * 0.40)
# sonnet 세션 중 탐색/단순 리뷰(약 30%)는 haiku로 이동 가능
sonnet_to_haiku = int(sonnet_sessions * 0.30)

savings = (opus_to_sonnet * OPUS_AVG - opus_to_sonnet * SONNET_AVG) + \
          (sonnet_to_haiku * SONNET_AVG - sonnet_to_haiku * HAIKU_AVG)
savings = max(savings, 0.0)

pct = round(savings / current_total * 100, 1) if current_total > 0 else 0

print(json.dumps({
    "current_total_usd": round(current_total, 4),
    "estimated_savings_usd": round(savings, 4),
    "savings_pct": pct,
    "opus_to_sonnet": opus_to_sonnet,
    "sonnet_to_haiku": sonnet_to_haiku,
}))
PYEOF
}

# ---------------------------------------------------------------------------
# 서브커맨드: analyze
# ---------------------------------------------------------------------------

cmd_analyze() {
    require_registry || exit 1

    _since="$(_days_ago "$DAYS_OPT")"
    _mdir="$(_metrics_dir)"

    if [ ! -d "$_mdir" ]; then
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            printf '{"subcommand":"analyze","project_id":"%s","error":"메트릭 없음"}\n' "$PROJECT_ID"
        else
            echo "=== 비용 분석: $PROJECT_ID ==="
            echo "  메트릭 없음: $_mdir 디렉토리가 없습니다."
        fi
        return 0
    fi

    # 비용 집계
    _agg="$(_aggregate_costs "$_since" "$MODEL_FILTER")"
    _total=$(echo "$_agg" | jq -r '.total_usd')
    _sessions=$(echo "$_agg" | jq -r '.sessions')
    _avg=$(echo "$_agg" | jq -r '.avg_per_session')
    _am_overhead=$(echo "$_agg" | jq -r '.auto_mode_overhead_usd')

    # 트렌드 계산
    _trend="$(_compute_trend)"
    _last7=$(echo "$_trend" | jq -r '.last_7_days_usd')
    _prev7=$(echo "$_trend" | jq -r '.prev_7_days_usd')
    _chg=$(echo "$_trend" | jq -r '.change_pct')

    # 모델별 분류
    _by_model=$(echo "$_agg" | jq -r '.by_model')
    _opus_cost=$(echo "$_by_model" | jq -r '.opus // 0')
    _sonnet_cost=$(echo "$_by_model" | jq -r '.sonnet // 0')
    _haiku_cost=$(echo "$_by_model" | jq -r '.haiku // 0')
    _unknown_cost=$(echo "$_by_model" | jq -r '.unknown // 0')

    if [ "$JSON_OUTPUT" -ne 1 ]; then
        echo "=== 비용 분석: $PROJECT_ID ==="
        echo "  기간: 최근 ${DAYS_OPT}일 (${_since} ~ $(_today))"
        [ -n "$MODEL_FILTER" ] && echo "  모델 필터: $MODEL_FILTER"
        echo ""
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{
  "subcommand": "analyze",
  "project_id": "%s",
  "period_days": %d,
  "since": "%s",
  "model_filter": "%s",
  "summary": {
    "total_usd": %s,
    "sessions": %s,
    "avg_per_session_usd": %s,
    "auto_mode_overhead_usd": %s
  },
  "by_model": %s,
  "trend": %s
}\n' \
            "$PROJECT_ID" "$DAYS_OPT" "$_since" "${MODEL_FILTER:-all}" \
            "$_total" "$_sessions" "$_avg" "$_am_overhead" \
            "$_by_model" "$_trend"
        return 0
    fi

    # 테이블 출력
    echo "  ┌─────────────────────────────────────────┐"
    printf "  │ %-39s │\n" "전체 요약"
    echo "  ├─────────────────────────────────────────┤"
    printf "  │ %-25s %12s │\n" "총 비용" "\$${_total}"
    printf "  │ %-25s %12s │\n" "세션 수" "${_sessions}개"
    printf "  │ %-25s %12s │\n" "세션당 평균" "\$${_avg}"
    printf "  │ %-25s %12s │\n" "Auto Mode 오버헤드" "\$${_am_overhead}"
    echo "  └─────────────────────────────────────────┘"
    echo ""

    echo "  ┌─────────────────────────────────────────┐"
    printf "  │ %-39s │\n" "모델별 비용"
    echo "  ├─────────────────────────────────────────┤"
    printf "  │ %-25s %12s │\n" "Opus 4.6" "\$${_opus_cost}"
    printf "  │ %-25s %12s │\n" "Sonnet 4.6" "\$${_sonnet_cost}"
    printf "  │ %-25s %12s │\n" "Haiku 4.5" "\$${_haiku_cost}"
    [ "$(echo "$_unknown_cost" | tr -d '0.')" != "" ] && \
        printf "  │ %-25s %12s │\n" "Unknown" "\$${_unknown_cost}"
    echo "  └─────────────────────────────────────────┘"
    echo ""

    echo "  ┌─────────────────────────────────────────┐"
    printf "  │ %-39s │\n" "7일 트렌드"
    echo "  ├─────────────────────────────────────────┤"
    printf "  │ %-25s %12s │\n" "최근 7일" "\$${_last7}"
    printf "  │ %-25s %12s │\n" "이전 7일" "\$${_prev7}"
    if [ "$_chg" = "null" ]; then
        printf "  │ %-25s %12s │\n" "변화율" "(이전 데이터 없음)"
    elif python3 -c "import sys; sys.exit(0 if float('$_chg') > 0 else 1)" 2>/dev/null; then
        printf "  │ %-25s %12s │\n" "변화율" "+${_chg}% (증가)"
    else
        printf "  │ %-25s %12s │\n" "변화율" "${_chg}% (감소)"
    fi
    echo "  └─────────────────────────────────────────┘"
}

# ---------------------------------------------------------------------------
# 서브커맨드: routing
# ---------------------------------------------------------------------------

cmd_routing() {
    require_registry || exit 1

    _since="$(_days_ago 30)"
    _dist="$(_model_usage_distribution "$_since")"
    _total_sess=$(echo "$_dist" | jq -r '.total_sessions')

    _savings_json="$(_estimate_routing_savings "$_dist")"
    _save_usd=$(echo "$_savings_json" | jq -r '.estimated_savings_usd')
    _save_pct=$(echo "$_savings_json" | jq -r '.savings_pct')
    _opus_to_sonnet=$(echo "$_savings_json" | jq -r '.opus_to_sonnet')
    _sonnet_to_haiku=$(echo "$_savings_json" | jq -r '.sonnet_to_haiku')
    _current_total=$(echo "$_savings_json" | jq -r '.current_total_usd')

    # 현재 모델 분포 추출
    _opus_sess=$(echo "$_dist" | jq -r '.distribution.opus.sessions // 0')
    _opus_pct=$(echo "$_dist" | jq -r '.distribution.opus.pct // 0')
    _sonnet_sess=$(echo "$_dist" | jq -r '.distribution.sonnet.sessions // 0')
    _sonnet_pct=$(echo "$_dist" | jq -r '.distribution.sonnet.pct // 0')
    _haiku_sess=$(echo "$_dist" | jq -r '.distribution.haiku.sessions // 0')
    _haiku_pct=$(echo "$_dist" | jq -r '.distribution.haiku.pct // 0')

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{
  "subcommand": "routing",
  "project_id": "%s",
  "current_distribution": %s,
  "recommendations": {
    "opus_use_cases": ["아키텍처 설계", "복합 추론", "코드 리뷰 에이전트"],
    "sonnet_use_cases": ["일반 코딩", "/batch 작업"],
    "haiku_use_cases": ["탐색/grep", "단순 리뷰", "서브에이전트"]
  },
  "estimated_savings": %s
}\n' \
            "$PROJECT_ID" "$_dist" "$_savings_json"
        return 0
    fi

    echo "=== 모델 라우팅 권고: $PROJECT_ID ==="
    echo "  분석 기간: 최근 30일 | 전체 세션: ${_total_sess}개"
    echo ""

    echo "  ┌──────────────────────────────────────────────────────────────┐"
    printf "  │ %-60s │\n" "현재 모델 사용 분포"
    echo "  ├────────────────┬──────────────┬────────┬────────────────────┤"
    printf "  │ %-14s │ %-12s │ %-6s │ %-18s │\n" "모델" "세션 수" "비율" "권장 용도"
    echo "  ├────────────────┼──────────────┼────────┼────────────────────┤"
    printf "  │ %-14s │ %12s │ %5s%% │ %-18s │\n" "Opus 4.6" "$_opus_sess" "$_opus_pct" "아키텍처/코드리뷰"
    printf "  │ %-14s │ %12s │ %5s%% │ %-18s │\n" "Sonnet 4.6" "$_sonnet_sess" "$_sonnet_pct" "일반 코딩/batch"
    printf "  │ %-14s │ %12s │ %5s%% │ %-18s │\n" "Haiku 4.5" "$_haiku_sess" "$_haiku_pct" "탐색/서브에이전트"
    echo "  └────────────────┴──────────────┴────────┴────────────────────┘"
    echo ""

    echo "  권장 라우팅 규칙:"
    echo "    • 아키텍처/복합 추론          → Opus 4.6"
    echo "    • 일반 코딩                   → Sonnet 4.6"
    echo "    • 탐색/grep/단순 리뷰         → Haiku 4.5"
    echo "    • 서브에이전트                → Haiku 4.5"
    echo "    • 코드 리뷰 에이전트          → Opus 4.6"
    echo "    • /batch 작업                 → Sonnet 4.6"
    echo ""

    echo "  절감 추정:"
    printf "    현재 30일 총 비용:            \$%s\n" "$_current_total"
    printf "    권장 라우팅 적용 시 절감:     \$%s (약 %s%%)\n" "$_save_usd" "$_save_pct"
    if [ "$_opus_to_sonnet" -gt 0 ] 2>/dev/null; then
        echo "    - Opus → Sonnet 이동 가능 세션: ${_opus_to_sonnet}개"
    fi
    if [ "$_sonnet_to_haiku" -gt 0 ] 2>/dev/null; then
        echo "    - Sonnet → Haiku 이동 가능 세션: ${_sonnet_to_haiku}개"
    fi
}

# ---------------------------------------------------------------------------
# 서브커맨드: daily-check
# ---------------------------------------------------------------------------

cmd_daily_check() {
    require_registry || exit 1

    _limit="$(_read_daily_limit)"
    _today_cost_val="$(_today_cost)"
    _today_str="$(_today)"

    # 한도 미설정 시
    if python3 -c "import sys; sys.exit(0 if float('$_limit') <= 0 else 1)" 2>/dev/null; then
        if [ "$JSON_OUTPUT" -eq 1 ]; then
            printf '{"subcommand":"daily-check","project_id":"%s","date":"%s","today_usd":%s,"limit_usd":null,"status":"no-limit"}\n' \
                "$PROJECT_ID" "$_today_str" "$_today_cost_val"
        else
            echo "=== 일일 비용 확인: $PROJECT_ID ==="
            echo "  날짜: $_today_str"
            printf "  오늘 사용: \$%s\n" "$_today_cost_val"
            echo "  한도: 미설정 (set-limit으로 설정 가능)"
        fi
        return 0
    fi

    # 비율 계산
    _pct=$(python3 -c "
usd = float('$_today_cost_val')
limit = float('$_limit')
pct = usd / limit * 100 if limit > 0 else 0
print(round(pct, 1))
")

    # 상태 결정
    _status="ok"
    _icon="정상"
    if python3 -c "import sys; sys.exit(0 if float('$_pct') >= 100 else 1)" 2>/dev/null; then
        _status="critical"
        _icon="위험 — 한도 초과"
    elif python3 -c "import sys; sys.exit(0 if float('$_pct') >= 80 else 1)" 2>/dev/null; then
        _status="warning"
        _icon="경고 — 한도의 80% 이상"
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"subcommand":"daily-check","project_id":"%s","date":"%s","today_usd":%s,"limit_usd":%s,"usage_pct":%s,"status":"%s"}\n' \
            "$PROJECT_ID" "$_today_str" "$_today_cost_val" "$_limit" "$_pct" "$_status"
    else
        echo "=== 일일 비용 확인: $PROJECT_ID ==="
        echo "  날짜: $_today_str"
        printf "  오늘 사용: \$%s\n" "$_today_cost_val"
        printf "  일일 한도: \$%s\n" "$_limit"
        printf "  사용률:    %s%% — %s\n" "$_pct" "$_icon"
    fi

    # Stop hook 연동: critical이면 exit 1
    if [ "$_status" = "critical" ]; then
        echo "" >&2
        echo "  [비용 한도 초과] 오늘 비용이 일일 한도(\$$_limit)를 초과했습니다." >&2
        echo "  Stop 훅: 세션을 종료하거나 한도를 조정하세요." >&2
        return 1
    fi

    return 0
}

# ---------------------------------------------------------------------------
# 서브커맨드: set-limit
# ---------------------------------------------------------------------------

cmd_set_limit() {
    if [ -z "$DAILY_USD" ]; then
        echo "오류: daily_usd 인수가 필요합니다." >&2
        echo "  사용법: set-limit <project_id> <daily_usd>" >&2
        exit 2
    fi

    # 양수 검증
    if ! python3 -c "
import sys
try:
    v = float('$DAILY_USD')
    sys.exit(0 if v > 0 else 1)
except ValueError:
    sys.exit(1)
" 2>/dev/null; then
        echo "오류: daily_usd는 양수여야 합니다: $DAILY_USD" >&2
        exit 1
    fi

    require_registry || exit 1
    _ensure_config_dir

    _cf="$(_config_file)"
    _ts="$(_utc_timestamp)"

    # 기존 설정 읽기 (없으면 빈 객체)
    if [ -f "$_cf" ]; then
        _existing="$(cat "$_cf")"
    else
        _existing="{}"
    fi

    # daily_limit_usd 업데이트
    _new_config="$(echo "$_existing" | jq \
        --arg usd "$DAILY_USD" \
        --arg ts "$_ts" \
        '. + {daily_limit_usd: ($usd | tonumber), updated_at: $ts}')"

    registry_write_locked "$_cf" "$_new_config"

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        printf '{"subcommand":"set-limit","project_id":"%s","daily_limit_usd":%s,"updated_at":"%s"}\n' \
            "$PROJECT_ID" "$DAILY_USD" "$_ts"
    else
        echo "=== 일일 한도 설정 완료 ==="
        echo "  프로젝트: $PROJECT_ID"
        printf "  일일 한도: \$%s\n" "$DAILY_USD"
        echo "  저장 위치: $_cf"
    fi
}

# ---------------------------------------------------------------------------
# 서브커맨드: effort-recommend
# ---------------------------------------------------------------------------

cmd_effort_recommend() {
    require_registry || exit 1

    _since="$(_days_ago 30)"
    _agg="$(_aggregate_costs "$_since" "")"
    _avg=$(echo "$_agg" | jq -r '.avg_per_session')
    _sessions=$(echo "$_agg" | jq -r '.sessions')
    _by_model=$(echo "$_agg" | jq -r '.by_model')
    _opus_cost=$(echo "$_by_model" | jq -r '.opus // 0')
    _total=$(echo "$_agg" | jq -r '.total_usd')

    # 비율 계산: opus 비용 / 총 비용
    _opus_ratio=0
    if python3 -c "import sys; sys.exit(0 if float('$_total') > 0 else 1)" 2>/dev/null; then
        _opus_ratio=$(python3 -c "print(round(float('$_opus_cost') / float('$_total') * 100, 1))")
    fi

    # 권고 생성
    _high_session_cost=0
    if python3 -c "import sys; sys.exit(0 if float('$_avg') > 5.0 else 1)" 2>/dev/null; then
        _high_session_cost=1
    fi

    _heavy_opus=0
    if python3 -c "import sys; sys.exit(0 if float('$_opus_ratio') >= 80.0 else 1)" 2>/dev/null; then
        _heavy_opus=1
    fi

    if [ "$JSON_OUTPUT" -eq 1 ]; then
        _presets="[]"
        if [ "$_high_session_cost" -eq 1 ]; then
            _presets='[{"type":"global","suggestion":"effort:low를 기본값으로 사용","command":"--effort low"},{"type":"exploration","suggestion":"탐색/리뷰에 haiku 사용","model":"haiku"}]'
        fi
        if [ "$_heavy_opus" -eq 1 ]; then
            _presets="$(echo "$_presets" | jq '. + [{"type":"routing","suggestion":"작업 유형별 모델 분리","rules":{"architecture":"opus","coding":"sonnet","exploration":"haiku"}}]')"
        fi
        printf '{"subcommand":"effort-recommend","project_id":"%s","avg_session_usd":%s,"opus_ratio_pct":%s,"sessions":%s,"presets":%s}\n' \
            "$PROJECT_ID" "$_avg" "$_opus_ratio" "$_sessions" "$_presets"
        return 0
    fi

    echo "=== Effort 레벨 권고: $PROJECT_ID ==="
    echo "  최근 30일 기준"
    echo ""
    printf "  세션당 평균 비용:   \$%s\n" "$_avg"
    printf "  Opus 비용 비율:     %s%%\n" "$_opus_ratio"
    printf "  총 세션 수:         %s개\n" "$_sessions"
    echo ""

    echo "  ┌─────────────────────────────────────────────────────────────┐"
    printf "  │ %-59s │\n" "권고 사항"
    echo "  ├─────────────────────────────────────────────────────────────┤"

    if [ "$_high_session_cost" -eq 1 ]; then
        printf "  │ %-59s │\n" "[비용 절감] 세션당 평균 비용이 \$5 초과"
        printf "  │   %-57s │\n" "→ effort:low를 기본 설정으로 사용하세요"
        printf "  │   %-57s │\n" "→ 명령 예: claude --effort low <task>"
        printf "  │   %-57s │\n" "→ 단순 탐색/grep에는 Haiku 4.5 사용 권장"
        echo "  ├─────────────────────────────────────────────────────────────┤"
    fi

    if [ "$_heavy_opus" -eq 1 ]; then
        printf "  │ %-59s │\n" "[모델 다양화] Opus 비용 비율이 80% 이상"
        printf "  │   %-57s │\n" "→ 작업 유형별 모델 분리 적용:"
        printf "  │     %-55s │\n" "- 아키텍처/설계       → Opus 4.6"
        printf "  │     %-55s │\n" "- 일반 코딩/수정      → Sonnet 4.6"
        printf "  │     %-55s │\n" "- 탐색/파일 검색      → Haiku 4.5"
        printf "  │     %-55s │\n" "- 서브에이전트 작업   → Haiku 4.5"
        echo "  ├─────────────────────────────────────────────────────────────┤"
    fi

    if [ "$_high_session_cost" -eq 0 ] && [ "$_heavy_opus" -eq 0 ]; then
        printf "  │ %-59s │\n" "현재 비용 패턴이 효율적입니다. 별도 조정 불필요."
    fi

    echo "  └─────────────────────────────────────────────────────────────┘"
    echo ""

    echo "  Effort 프리셋 (commands/agents용):"
    echo "    기본형:     --effort medium  (균형 모드)"
    echo "    절약형:     --effort low     (빠른 탐색/단순 작업)"
    echo "    심화형:     --effort high    (아키텍처/복합 추론 전용)"
    echo ""
    echo "  에이전트 권장 설정:"
    echo "    subagents:  model: haiku,   effort: low"
    echo "    code-review: model: opus,   effort: high"
    echo "    batch-jobs: model: sonnet,  effort: medium"
}

# ---------------------------------------------------------------------------
# 디스패치
# ---------------------------------------------------------------------------

case "$SUBCOMMAND" in
    analyze)          cmd_analyze ;;
    routing)          cmd_routing ;;
    daily-check)      cmd_daily_check ;;
    set-limit)        cmd_set_limit ;;
    effort-recommend) cmd_effort_recommend ;;
    *)
        echo "알 수 없는 서브커맨드: $SUBCOMMAND" >&2
        echo "유효한 서브커맨드: analyze, routing, daily-check, set-limit, effort-recommend" >&2
        exit 2
        ;;
esac
