#!/usr/bin/env python3
"""
automation/permission-denied-analyzer.py — PermissionDenied 패턴 분석기.

learner metrics에서 auto_mode.blocked_patterns 데이터를 읽어
차단 패턴을 집계하고, 규칙 최적화 제안을 생성한다.

분석 항목:
  - 가장 많이 차단된 명령 Top-10
  - 5회 초과 차단 명령 → soft_deny 이동 제안
  - soft_deny에 있지만 실제 차단된 적 없는 명령 → 제거 제안
  - 차단률 추세 (increasing / decreasing / stable)

Usage:
    python3 automation/permission-denied-analyzer.py <project_id>
    python3 automation/permission-denied-analyzer.py <project_id> --json
    python3 automation/permission-denied-analyzer.py <project_id> --days 14
    python3 automation/permission-denied-analyzer.py <project_id> --suggest

Exit codes:
    0 = analysis complete
    1 = error
    2 = usage error
"""

import json
import os
import sys
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

# ---------------------------------------------------------------------------
# 상수
# ---------------------------------------------------------------------------

DEFAULT_DAYS = 30
FREQUENT_BLOCK_THRESHOLD = 5  # 이 횟수 초과 시 soft_deny 이동 제안
TOP_N = 10

REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.join(os.path.expanduser("~"), ".claude", "harness-registry"),
)

# ---------------------------------------------------------------------------
# 인수 파싱
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    args = {
        "project_id": "",
        "json_output": False,
        "days": DEFAULT_DAYS,
        "suggest": False,
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--suggest":
            args["suggest"] = True
        elif a == "--days" and i + 1 < len(argv):
            i += 1
            try:
                args["days"] = int(argv[i])
            except ValueError:
                print(f"Error: --days requires an integer, got: {argv[i]}", file=sys.stderr)
                sys.exit(2)
        elif a.startswith("-"):
            print(f"Unknown flag: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        elif not args["project_id"]:
            args["project_id"] = a
        else:
            print(f"Unexpected argument: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        i += 1

    if not args["project_id"]:
        _print_usage()
        sys.exit(2)

    return args


def _print_usage():
    print(
        "Usage: permission-denied-analyzer.py <project_id> [--json] [--days <N>] [--suggest]",
        file=sys.stderr,
    )


# ---------------------------------------------------------------------------
# 메트릭 로딩
# ---------------------------------------------------------------------------


def load_metrics(project_id: str, days: int) -> list[dict]:
    """지정된 프로젝트의 JSONL 메트릭 파일을 읽어 엔트리 목록을 반환."""
    metrics_dir = Path(REGISTRY_DIR) / "metrics" / project_id
    if not metrics_dir.exists():
        return []

    cutoff = datetime.now(timezone.utc) - timedelta(days=days)
    cutoff_str = cutoff.strftime("%Y-%m-%d")

    entries = []
    for f in sorted(metrics_dir.glob("*.jsonl")):
        date_str = f.stem
        if date_str < cutoff_str:
            continue
        try:
            with open(f) as fh:
                for line in fh:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        entries.append(json.loads(line))
                    except json.JSONDecodeError:
                        continue
        except OSError:
            continue
    return entries


# ---------------------------------------------------------------------------
# 차단 패턴 집계
# ---------------------------------------------------------------------------


def aggregate_blocked_patterns(metrics: list[dict]) -> Counter:
    """모든 세션의 auto_mode.blocked_patterns를 집계."""
    counter: Counter = Counter()
    for m in metrics:
        patterns = m.get("auto_mode", {}).get("blocked_patterns", [])
        if isinstance(patterns, list):
            for p in patterns:
                if isinstance(p, str) and p:
                    counter[p] += 1
    return counter


def get_am_sessions(metrics: list[dict]) -> list[dict]:
    """Auto Mode가 활성화된 세션만 필터링."""
    return [m for m in metrics if m.get("auto_mode", {}).get("enabled")]


# ---------------------------------------------------------------------------
# 현재 soft_deny 규칙 로드
# ---------------------------------------------------------------------------


def load_current_soft_deny(project_id: str) -> list[str]:
    """
    레지스트리에서 프로젝트의 현재 soft_deny 규칙을 조회.
    settings.local.json이 없으면 빈 리스트 반환.
    프로젝트 디렉토리를 추론할 수 없으므로 레지스트리 profile로 시도.
    """
    profile_path = Path(REGISTRY_DIR) / "projects" / project_id / "profile.json"
    if not profile_path.exists():
        return []
    try:
        with open(profile_path) as f:
            profile = json.load(f)
        # profile에 auto_mode_soft_deny 키가 있으면 사용
        return profile.get("auto_mode_soft_deny", [])
    except (json.JSONDecodeError, OSError):
        return []


# ---------------------------------------------------------------------------
# 추세 분석
# ---------------------------------------------------------------------------


def analyze_trend(metrics: list[dict], days: int) -> str:
    """
    차단률 추세 분석: increasing / decreasing / stable.

    기간을 절반으로 나눠 전반부 vs 후반부 차단률을 비교.
    5% 이상 차이나면 증가/감소, 그 미만이면 stable.
    """
    if not metrics or days < 2:
        return "insufficient_data"

    # 타임스탬프로 정렬
    sorted_metrics = sorted(
        [m for m in metrics if m.get("timestamp")],
        key=lambda m: m["timestamp"],
    )
    if len(sorted_metrics) < 4:
        return "insufficient_data"

    mid = len(sorted_metrics) // 2
    first_half = sorted_metrics[:mid]
    second_half = sorted_metrics[mid:]

    def block_rate(sessions: list[dict]) -> float:
        am_sessions = [m for m in sessions if m.get("auto_mode", {}).get("enabled")]
        if not am_sessions:
            return 0.0
        total_blocked = sum(m["auto_mode"].get("permissions_blocked", 0) for m in am_sessions)
        total_approved = sum(m["auto_mode"].get("permissions_auto_approved", 0) for m in am_sessions)
        total_fallback = sum(m["auto_mode"].get("permissions_fallback_to_manual", 0) for m in am_sessions)
        total = total_blocked + total_approved + total_fallback
        return (total_blocked / total * 100) if total > 0 else 0.0

    rate_first = block_rate(first_half)
    rate_second = block_rate(second_half)
    diff = rate_second - rate_first

    if diff > 5.0:
        return "increasing"
    elif diff < -5.0:
        return "decreasing"
    else:
        return "stable"


# ---------------------------------------------------------------------------
# 규칙 최적화 제안 생성
# ---------------------------------------------------------------------------


def generate_suggestions(
    counter: Counter,
    current_soft_deny: list[str],
    am_sessions: list[dict],
) -> dict:
    """
    차단 데이터를 바탕으로 규칙 최적화 제안을 생성.

    반환:
        {
            "move_to_soft_deny": [...],   # deny에서 soft_deny로 이동 제안
            "remove_from_soft_deny": [...],  # soft_deny에서 제거 제안
            "consider_allow": [...],      # allow로 격상 제안 (차단률 낮은 경우)
        }
    """
    suggestions: dict[str, list[dict]] = {
        "move_to_soft_deny": [],
        "remove_from_soft_deny": [],
        "consider_allow": [],
    }

    soft_deny_set = set(current_soft_deny)

    # 5회 초과 차단된 패턴 → soft_deny 이동 제안
    for pattern, count in counter.items():
        if count > FREQUENT_BLOCK_THRESHOLD and pattern not in soft_deny_set:
            suggestions["move_to_soft_deny"].append({
                "command": pattern,
                "blocked_count": count,
                "reason": f"{count}회 차단 — 자주 사용되는 명령, soft_deny로 완화 고려",
            })

    # soft_deny에 있지만 한 번도 차단되지 않은 패턴 → 제거 제안
    all_blocked_patterns = set(counter.keys())
    for cmd in current_soft_deny:
        if cmd not in all_blocked_patterns:
            suggestions["remove_from_soft_deny"].append({
                "command": cmd,
                "reason": "분석 기간 중 차단 기록 없음 — 불필요한 규칙일 수 있음",
            })

    # 1~2회만 차단된 패턴 중 allow 격상 고려 (노이즈 가능성)
    for pattern, count in counter.items():
        if count <= 2 and pattern not in soft_deny_set:
            suggestions["consider_allow"].append({
                "command": pattern,
                "blocked_count": count,
                "reason": f"{count}회만 차단 — allow 격상 또는 패턴 재검토 고려",
            })

    # 각 목록을 차단 횟수 기준 정렬 (내림차순)
    suggestions["move_to_soft_deny"].sort(key=lambda x: x["blocked_count"], reverse=True)
    suggestions["consider_allow"].sort(key=lambda x: x["blocked_count"], reverse=True)

    return suggestions


# ---------------------------------------------------------------------------
# 메인 분석
# ---------------------------------------------------------------------------


def run_analysis(project_id: str, days: int, suggest: bool) -> dict:
    """전체 분석 실행 후 구조화된 결과 반환."""
    metrics = load_metrics(project_id, days)
    am_sessions = get_am_sessions(metrics)
    blocked_counter = aggregate_blocked_patterns(metrics)

    top_blocked = [
        {"command": cmd, "count": count}
        for cmd, count in blocked_counter.most_common(TOP_N)
    ]

    trend = analyze_trend(metrics, days)

    # 전체 차단률
    total_blocked_decisions = sum(c for c in blocked_counter.values())
    total_am_decisions = 0
    for m in am_sessions:
        am = m.get("auto_mode", {})
        total_am_decisions += (
            am.get("permissions_auto_approved", 0)
            + am.get("permissions_blocked", 0)
            + am.get("permissions_fallback_to_manual", 0)
        )
    block_rate_pct = (
        round(total_blocked_decisions / total_am_decisions * 100, 1)
        if total_am_decisions > 0
        else 0.0
    )

    result: dict = {
        "project_id": project_id,
        "analysis_date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "period_days": days,
        "total_sessions": len(metrics),
        "auto_mode_sessions": len(am_sessions),
        "total_am_decisions": total_am_decisions,
        "total_blocked_decisions": total_blocked_decisions,
        "block_rate_pct": block_rate_pct,
        "top_blocked": top_blocked,
        "trend": trend,
    }

    if suggest:
        current_soft_deny = load_current_soft_deny(project_id)
        suggestions = generate_suggestions(blocked_counter, current_soft_deny, am_sessions)
        result["current_soft_deny_count"] = len(current_soft_deny)
        result["suggestions"] = suggestions
    else:
        result["suggestions"] = None

    return result


# ---------------------------------------------------------------------------
# 텍스트 출력
# ---------------------------------------------------------------------------


def format_text(result: dict) -> str:
    lines = []
    pid = result["project_id"]
    days = result["period_days"]
    total = result["total_sessions"]
    am_sess = result["auto_mode_sessions"]

    lines.append(f"=== PermissionDenied 분석: {pid} ({days}일, {total}개 세션) ===")
    lines.append("")

    lines.append(f"[Auto Mode 통계]")
    lines.append(f"  Auto Mode 활성 세션: {am_sess}개")
    lines.append(f"  총 판정 횟수: {result['total_am_decisions']}")
    lines.append(f"  총 차단 횟수: {result['total_blocked_decisions']}")
    lines.append(f"  차단률: {result['block_rate_pct']}%")

    trend_label = {
        "increasing": "증가 추세 (주의 필요)",
        "decreasing": "감소 추세 (개선 중)",
        "stable": "안정적",
        "insufficient_data": "데이터 부족",
    }
    lines.append(f"  추세: {trend_label.get(result['trend'], result['trend'])}")
    lines.append("")

    top_blocked = result.get("top_blocked", [])
    if top_blocked:
        lines.append(f"[Top-{len(top_blocked)} 차단 패턴]")
        for i, entry in enumerate(top_blocked, 1):
            lines.append(f"  {i:2}. {entry['command']}  ({entry['count']}회)")
        lines.append("")
    else:
        lines.append("[차단 패턴] 데이터 없음")
        lines.append("")

    suggestions = result.get("suggestions")
    if suggestions is not None:
        lines.append("[규칙 최적화 제안]")

        move_list = suggestions.get("move_to_soft_deny", [])
        if move_list:
            lines.append(f"  soft_deny로 이동 권장 ({len(move_list)}개):")
            for s in move_list:
                lines.append(f"    + {s['command']}  # {s['reason']}")
        else:
            lines.append("  soft_deny 이동 권장: 없음")

        remove_list = suggestions.get("remove_from_soft_deny", [])
        if remove_list:
            lines.append(f"  soft_deny에서 제거 권장 ({len(remove_list)}개):")
            for s in remove_list:
                lines.append(f"    - {s['command']}  # {s['reason']}")
        else:
            lines.append("  soft_deny 제거 권장: 없음")

        allow_list = suggestions.get("consider_allow", [])
        if allow_list:
            lines.append(f"  allow 격상 검토 ({len(allow_list)}개):")
            for s in allow_list[:5]:
                lines.append(f"    ? {s['command']}  # {s['reason']}")
        lines.append("")

    if total == 0:
        lines.append("메트릭 데이터 없음. /harness learn으로 먼저 메트릭을 수집하세요.")

    return "\n".join(lines)


# ---------------------------------------------------------------------------
# 진입점
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])
    result = run_analysis(args["project_id"], args["days"], args["suggest"])

    if args["json_output"]:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(format_text(result))


if __name__ == "__main__":
    main()
