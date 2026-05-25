#!/usr/bin/env python3
"""
learner/analyze.py — Metric aggregation and pattern analysis.

Reads JSONL metric files from the registry and produces aggregate analysis:
  - Session trends (context usage, cost, compactions)
  - Auto Mode rejection pattern analysis
  - /loop cost-efficiency analysis
  - Background agent utilization
  - Cloud Tasks success rate
  - Auto-Fix effectiveness

Usage:
    python3 learner/analyze.py <project_id> [--json] [--days <N>] [--verbose]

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
# Constants
# ---------------------------------------------------------------------------

DEFAULT_DAYS = 30
REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.join(os.path.expanduser("~"), ".claude", "harness-registry"),
)

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    args = {"project_id": "", "json_output": False, "days": DEFAULT_DAYS, "verbose": False}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--verbose":
            args["verbose"] = True
        elif a == "--days" and i + 1 < len(argv):
            i += 1
            args["days"] = int(argv[i])
        elif a.startswith("-"):
            print(f"Unknown flag: {a}", file=sys.stderr)
            sys.exit(2)
        elif not args["project_id"]:
            args["project_id"] = a
        else:
            print(f"Unexpected argument: {a}", file=sys.stderr)
            sys.exit(2)
        i += 1
    if not args["project_id"]:
        print("Usage: analyze.py <project_id> [--json] [--days <N>] [--verbose]", file=sys.stderr)
        sys.exit(2)
    return args


# ---------------------------------------------------------------------------
# Metric loading
# ---------------------------------------------------------------------------


def load_metrics(project_id: str, days: int) -> list[dict]:
    """Load JSONL metrics from registry for the given project within the date range."""
    metrics_dir = Path(REGISTRY_DIR) / "metrics" / project_id
    if not metrics_dir.exists():
        return []

    cutoff = datetime.now(timezone.utc) - timedelta(days=days)
    cutoff_str = cutoff.strftime("%Y-%m-%d")

    entries = []
    for f in sorted(metrics_dir.glob("*.jsonl")):
        # Filename is YYYY-MM-DD.jsonl
        date_str = f.stem
        if date_str < cutoff_str:
            continue
        with open(f) as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    entries.append(json.loads(line))
                except json.JSONDecodeError:
                    continue
    return entries


# ---------------------------------------------------------------------------
# Analysis functions
# ---------------------------------------------------------------------------


def analyze_context(metrics: list[dict]) -> dict:
    """Analyze context usage trends."""
    if not metrics:
        return {"sessions": 0, "avg_usage_pct": 0, "max_usage_pct": 0, "total_compactions": 0, "avg_compactions": 0}

    usages = [m.get("context", {}).get("usage_pct", 0) for m in metrics]
    compactions = [m.get("context", {}).get("compactions", 0) for m in metrics]

    return {
        "sessions": len(metrics),
        "avg_usage_pct": round(sum(usages) / len(usages), 1),
        "max_usage_pct": round(max(usages), 1),
        "total_compactions": sum(compactions),
        "avg_compactions": round(sum(compactions) / len(compactions), 1),
    }


def analyze_cost(metrics: list[dict]) -> dict:
    """Analyze cost trends by model."""
    if not metrics:
        return {"total_usd": 0, "avg_session_usd": 0, "by_model": {}, "total_input_tokens": 0, "total_output_tokens": 0}

    total_usd = sum(m.get("cost", {}).get("total_usd", 0) for m in metrics)
    total_in = sum(m.get("cost", {}).get("input_tokens", 0) for m in metrics)
    total_out = sum(m.get("cost", {}).get("output_tokens", 0) for m in metrics)

    by_model: dict[str, dict] = defaultdict(lambda: {"sessions": 0, "total_usd": 0})
    for m in metrics:
        model = m.get("cost", {}).get("model", "unknown")
        by_model[model]["sessions"] += 1
        by_model[model]["total_usd"] += m.get("cost", {}).get("total_usd", 0)

    for v in by_model.values():
        v["total_usd"] = round(v["total_usd"], 4)

    return {
        "total_usd": round(total_usd, 4),
        "avg_session_usd": round(total_usd / len(metrics), 4) if metrics else 0,
        "by_model": dict(by_model),
        "total_input_tokens": total_in,
        "total_output_tokens": total_out,
    }


def analyze_auto_mode(metrics: list[dict]) -> dict:
    """Analyze Auto Mode rejection patterns."""
    am_sessions = [m for m in metrics if m.get("auto_mode", {}).get("enabled")]
    if not am_sessions:
        return {"enabled_sessions": 0, "total_approved": 0, "total_blocked": 0, "total_fallback": 0, "block_rate_pct": 0, "blocked_patterns": [], "overhead_tokens": 0, "recommendation": "no_data"}

    total_approved = sum(m["auto_mode"].get("permissions_auto_approved", 0) for m in am_sessions)
    total_blocked = sum(m["auto_mode"].get("permissions_blocked", 0) for m in am_sessions)
    total_fallback = sum(m["auto_mode"].get("permissions_fallback_to_manual", 0) for m in am_sessions)
    total_overhead = sum(m["auto_mode"].get("classifier_overhead_tokens", 0) for m in am_sessions)

    # Aggregate blocked patterns
    pattern_counter: Counter = Counter()
    for m in am_sessions:
        for p in m.get("auto_mode", {}).get("blocked_patterns", []):
            pattern_counter[p] += 1

    total_decisions = total_approved + total_blocked + total_fallback
    block_rate = round((total_blocked / total_decisions * 100) if total_decisions > 0 else 0, 1)

    # Recommendation
    if block_rate > 20:
        rec = "high_block_rate"
    elif block_rate > 10:
        rec = "moderate_block_rate"
    elif total_overhead > 50000:
        rec = "high_overhead"
    else:
        rec = "healthy"

    return {
        "enabled_sessions": len(am_sessions),
        "total_approved": total_approved,
        "total_blocked": total_blocked,
        "total_fallback": total_fallback,
        "block_rate_pct": block_rate,
        "blocked_patterns": pattern_counter.most_common(10),
        "overhead_tokens": total_overhead,
        "recommendation": rec,
    }


def analyze_scheduling(metrics: list[dict]) -> dict:
    """Analyze /loop cost efficiency."""
    loop_sessions = [m for m in metrics if m.get("scheduling", {}).get("loop_executions", 0) > 0]
    if not loop_sessions:
        return {"loop_sessions": 0, "total_executions": 0, "total_tokens": 0, "tokens_per_execution": 0, "cost_efficiency": "no_data"}

    total_exec = sum(m["scheduling"]["loop_executions"] for m in loop_sessions)
    total_tokens = sum(m["scheduling"].get("loop_total_tokens", 0) for m in loop_sessions)
    tokens_per_exec = round(total_tokens / total_exec) if total_exec > 0 else 0

    # Cost efficiency assessment
    if tokens_per_exec > 50000:
        eff = "inefficient"
    elif tokens_per_exec > 20000:
        eff = "moderate"
    else:
        eff = "efficient"

    return {
        "loop_sessions": len(loop_sessions),
        "total_executions": total_exec,
        "total_tokens": total_tokens,
        "tokens_per_execution": tokens_per_exec,
        "cost_efficiency": eff,
    }


def analyze_background_agents(metrics: list[dict]) -> dict:
    """Analyze background agent utilization."""
    bg_sessions = [m for m in metrics if m.get("background_agents", {}).get("spawned", 0) > 0]
    if not bg_sessions:
        return {"sessions_with_agents": 0, "total_spawned": 0, "total_completed": 0, "completion_rate_pct": 0, "partial_results": 0}

    total_spawn = sum(m["background_agents"]["spawned"] for m in bg_sessions)
    total_done = sum(m["background_agents"].get("completed", 0) for m in bg_sessions)
    total_partial = sum(m["background_agents"].get("partial_results", 0) for m in bg_sessions)
    comp_rate = round((total_done / total_spawn * 100) if total_spawn > 0 else 0, 1)

    return {
        "sessions_with_agents": len(bg_sessions),
        "total_spawned": total_spawn,
        "total_completed": total_done,
        "completion_rate_pct": comp_rate,
        "partial_results": total_partial,
    }


def analyze_cloud_tasks(metrics: list[dict]) -> dict:
    """Analyze Cloud Tasks success rate."""
    ct_sessions = [m for m in metrics if (m.get("cloud_tasks", {}).get("active", 0) + m.get("cloud_tasks", {}).get("completed_runs", 0)) > 0]
    if not ct_sessions:
        return {"sessions": 0, "total_completed": 0, "total_failed": 0, "success_rate_pct": 0, "total_tokens": 0}

    total_done = sum(m["cloud_tasks"].get("completed_runs", 0) for m in ct_sessions)
    total_fail = sum(m["cloud_tasks"].get("failed_runs", 0) for m in ct_sessions)
    total_tok = sum(m["cloud_tasks"].get("total_tokens", 0) for m in ct_sessions)
    total_runs = total_done + total_fail
    success_rate = round((total_done / total_runs * 100) if total_runs > 0 else 0, 1)

    return {
        "sessions": len(ct_sessions),
        "total_completed": total_done,
        "total_failed": total_fail,
        "success_rate_pct": success_rate,
        "total_tokens": total_tok,
    }


def analyze_auto_fix(metrics: list[dict]) -> dict:
    """Analyze Auto-Fix effectiveness."""
    af_sessions = [m for m in metrics if m.get("auto_fix", {}).get("prs_watched", 0) > 0]
    if not af_sessions:
        return {"sessions": 0, "total_prs": 0, "total_ci_fixes": 0, "total_review_addressed": 0, "total_auto_merges": 0}

    return {
        "sessions": len(af_sessions),
        "total_prs": sum(m["auto_fix"]["prs_watched"] for m in af_sessions),
        "total_ci_fixes": sum(m["auto_fix"].get("ci_fixes_applied", 0) for m in af_sessions),
        "total_review_addressed": sum(m["auto_fix"].get("review_comments_addressed", 0) for m in af_sessions),
        "total_auto_merges": sum(m["auto_fix"].get("auto_merges", 0) for m in af_sessions),
    }


# ---------------------------------------------------------------------------
# Main analysis
# ---------------------------------------------------------------------------


def run_analysis(project_id: str, days: int) -> dict:
    """Run full analysis and return structured result."""
    metrics = load_metrics(project_id, days)

    return {
        "project_id": project_id,
        "analysis_date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "period_days": days,
        "total_sessions": len(metrics),
        "context": analyze_context(metrics),
        "cost": analyze_cost(metrics),
        "auto_mode": analyze_auto_mode(metrics),
        "scheduling": analyze_scheduling(metrics),
        "background_agents": analyze_background_agents(metrics),
        "cloud_tasks": analyze_cloud_tasks(metrics),
        "auto_fix": analyze_auto_fix(metrics),
    }


# ---------------------------------------------------------------------------
# Text output
# ---------------------------------------------------------------------------


def format_text(result: dict) -> str:
    """Format analysis result as human-readable text."""
    lines = []
    pid = result["project_id"]
    days = result["period_days"]
    total = result["total_sessions"]

    lines.append(f"=== Learner Analysis: {pid} ({days}일, {total}개 세션) ===")
    lines.append("")

    # Context
    ctx = result["context"]
    if ctx["sessions"] > 0:
        lines.append(f"[컨텍스트]")
        lines.append(f"  평균 사용률: {ctx['avg_usage_pct']}%  |  최대: {ctx['max_usage_pct']}%")
        lines.append(f"  컴팩션 합계: {ctx['total_compactions']}  |  세션 평균: {ctx['avg_compactions']}")
        lines.append("")

    # Cost
    cost = result["cost"]
    if cost["total_usd"] > 0:
        lines.append(f"[비용]")
        lines.append(f"  총 비용: ${cost['total_usd']}  |  세션 평균: ${cost['avg_session_usd']}")
        for model, info in cost.get("by_model", {}).items():
            lines.append(f"  - {model}: {info['sessions']}회, ${info['total_usd']}")
        lines.append("")

    # Auto Mode
    am = result["auto_mode"]
    if am["enabled_sessions"] > 0:
        lines.append(f"[Auto Mode]")
        lines.append(f"  활성 세션: {am['enabled_sessions']}  |  차단률: {am['block_rate_pct']}%")
        lines.append(f"  승인: {am['total_approved']}  |  차단: {am['total_blocked']}  |  폴백: {am['total_fallback']}")
        lines.append(f"  분류기 오버헤드: {am['overhead_tokens']} 토큰")
        if am["blocked_patterns"]:
            lines.append(f"  차단 패턴 Top-5:")
            for pattern, count in am["blocked_patterns"][:5]:
                lines.append(f"    - {pattern}: {count}회")
        rec_map = {
            "healthy": "정상",
            "high_block_rate": "차단률 높음 — deny 규칙 조정 권장",
            "moderate_block_rate": "차단률 중간 — 모니터링 필요",
            "high_overhead": "분류기 오버헤드 높음 — 규칙 단순화 권장",
        }
        lines.append(f"  상태: {rec_map.get(am['recommendation'], am['recommendation'])}")
        lines.append("")

    # Scheduling
    sched = result["scheduling"]
    if sched["loop_sessions"] > 0:
        lines.append(f"[스케줄링 (/loop)]")
        lines.append(f"  세션: {sched['loop_sessions']}  |  실행 합계: {sched['total_executions']}")
        lines.append(f"  토큰/실행: {sched['tokens_per_execution']}  |  효율: {sched['cost_efficiency']}")
        lines.append("")

    # Background agents
    bg = result["background_agents"]
    if bg["sessions_with_agents"] > 0:
        lines.append(f"[배경 에이전트]")
        lines.append(f"  세션: {bg['sessions_with_agents']}  |  생성: {bg['total_spawned']}  |  완료: {bg['total_completed']}")
        lines.append(f"  완료율: {bg['completion_rate_pct']}%  |  부분 결과: {bg['partial_results']}")
        lines.append("")

    # Cloud Tasks
    ct = result["cloud_tasks"]
    if ct["sessions"] > 0:
        lines.append(f"[Cloud Tasks]")
        lines.append(f"  세션: {ct['sessions']}  |  완료: {ct['total_completed']}  |  실패: {ct['total_failed']}")
        lines.append(f"  성공률: {ct['success_rate_pct']}%  |  토큰: {ct['total_tokens']}")
        lines.append("")

    # Auto-Fix
    af = result["auto_fix"]
    if af["sessions"] > 0:
        lines.append(f"[Auto-Fix]")
        lines.append(f"  세션: {af['sessions']}  |  PR: {af['total_prs']}  |  CI 수정: {af['total_ci_fixes']}")
        lines.append(f"  리뷰 대응: {af['total_review_addressed']}  |  자동 머지: {af['total_auto_merges']}")
        lines.append("")

    if total == 0:
        lines.append("메트릭 데이터 없음. /harness learn으로 먼저 메트릭을 수집하세요.")

    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])
    result = run_analysis(args["project_id"], args["days"])

    if args["json_output"]:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(format_text(result))


if __name__ == "__main__":
    main()
