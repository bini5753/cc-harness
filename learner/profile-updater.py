#!/usr/bin/env python3
"""
learner/profile-updater.py — Profile auto-updater based on Learner analysis.

Reads analysis results and current profile, then generates update proposals:
  - Context budget adjustments
  - Cost profile tuning (model routing)
  - Auto Mode rule optimization
  - Scheduling parameter adjustments
  - Permission strategy refinements

Usage:
    python3 learner/profile-updater.py <project_id> [--json] [--dry-run] [--analysis-file <path>]

Exit codes:
    0 = proposals generated (or nothing to update)
    1 = error
    2 = usage error
"""

import json
import os
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.join(os.path.expanduser("~"), ".claude", "harness-registry"),
)

# Thresholds for generating proposals
THRESHOLDS = {
    "context_high_pct": 80,
    "context_compactions_high": 3,
    "cost_high_session_usd": 5.0,
    "auto_mode_high_block_rate": 20,
    "auto_mode_moderate_block_rate": 10,
    "auto_mode_high_overhead": 50000,
    "loop_inefficient_tokens": 50000,
    "loop_moderate_tokens": 20000,
    "bg_low_completion_rate": 80,
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    args = {"project_id": "", "json_output": False, "dry_run": False, "analysis_file": ""}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--dry-run":
            args["dry_run"] = True
        elif a == "--analysis-file" and i + 1 < len(argv):
            i += 1
            args["analysis_file"] = argv[i]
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
        print(
            "Usage: profile-updater.py <project_id> [--json] [--dry-run] [--analysis-file <path>]",
            file=sys.stderr,
        )
        sys.exit(2)
    return args


# ---------------------------------------------------------------------------
# Load data
# ---------------------------------------------------------------------------


def load_analysis(project_id: str, analysis_file: str) -> dict:
    """Load analysis data from file or run analyze.py."""
    if analysis_file and os.path.isfile(analysis_file):
        with open(analysis_file) as f:
            return json.load(f)

    # Try running analyze.py inline
    script_dir = Path(__file__).parent
    analyze_path = script_dir / "analyze.py"
    if analyze_path.exists():
        import subprocess

        result = subprocess.run(
            [sys.executable, str(analyze_path), project_id, "--json"],
            capture_output=True,
            text=True,
        )
        if result.returncode == 0 and result.stdout.strip():
            return json.loads(result.stdout)

    return {}


def load_profile(project_id: str) -> dict:
    """Load current project profile from registry."""
    profile_path = Path(REGISTRY_DIR) / "profiles" / "custom" / f"{project_id}.json"
    if profile_path.exists():
        with open(profile_path) as f:
            return json.load(f)
    return {}


# ---------------------------------------------------------------------------
# Proposal generation
# ---------------------------------------------------------------------------


def generate_proposals(analysis: dict, profile: dict) -> list[dict]:
    """Generate profile update proposals based on analysis."""
    proposals = []

    if not analysis or analysis.get("total_sessions", 0) == 0:
        return proposals

    # --- Context proposals ---
    ctx = analysis.get("context", {})
    if ctx.get("avg_usage_pct", 0) > THRESHOLDS["context_high_pct"]:
        proposals.append({
            "id": "ctx-reduce-persistent",
            "priority": "high",
            "area": "context_budget",
            "description": "컨텍스트 사용률이 높음 (평균 {pct}%) — persistent 토큰 절감 필요".format(
                pct=ctx["avg_usage_pct"]
            ),
            "current_value": profile.get("context_budget", {}).get("max_persistent_pct"),
            "proposed_action": "CLAUDE.md를 .claude/rules/로 분리하여 persistent 토큰 절감",
            "field": "context_budget.max_persistent_pct",
            "proposed_value": max((profile.get("context_budget", {}).get("max_persistent_pct", 10) - 2), 3),
        })

    if ctx.get("avg_compactions", 0) > THRESHOLDS["context_compactions_high"]:
        proposals.append({
            "id": "ctx-compaction-strategy",
            "priority": "medium",
            "area": "context_budget",
            "description": "세션당 컴팩션 평균 {c}회 — 세션 분할 또는 서브에이전트 활용 권장".format(
                c=ctx["avg_compactions"]
            ),
            "current_value": None,
            "proposed_action": "parallel_strategy에 서브에이전트 활용 추가",
            "field": "parallel_strategy.prefer_subagent",
            "proposed_value": True,
        })

    # --- Cost proposals ---
    cost = analysis.get("cost", {})
    if cost.get("avg_session_usd", 0) > THRESHOLDS["cost_high_session_usd"]:
        proposals.append({
            "id": "cost-model-routing",
            "priority": "high",
            "area": "cost_estimate",
            "description": "세션 평균 비용 ${usd} — 모델 라우팅 최적화 권장".format(
                usd=cost["avg_session_usd"]
            ),
            "current_value": profile.get("cost_estimate", {}).get("model_routing"),
            "proposed_action": "탐색/리뷰 작업에 Haiku, 구현에 Sonnet 할당",
            "field": "cost_estimate.model_routing",
            "proposed_value": {
                "exploration": "haiku",
                "review": "haiku",
                "implementation": "sonnet",
                "architecture": "opus",
            },
        })

    # --- Auto Mode proposals ---
    am = analysis.get("auto_mode", {})
    if am.get("recommendation") == "high_block_rate":
        blocked = am.get("blocked_patterns", [])
        top_patterns = [p[0] for p in blocked[:3]] if blocked else []
        proposals.append({
            "id": "am-reduce-blocks",
            "priority": "high",
            "area": "auto_mode",
            "description": "Auto Mode 차단률 {pct}% — deny 규칙 과잉".format(pct=am["block_rate_pct"]),
            "current_value": top_patterns,
            "proposed_action": "자주 차단되는 패턴을 soft_deny로 전환",
            "field": "permission_strategy.auto_mode.soft_deny",
            "proposed_value": top_patterns,
        })
    elif am.get("recommendation") == "high_overhead":
        proposals.append({
            "id": "am-reduce-overhead",
            "priority": "medium",
            "area": "auto_mode",
            "description": "Auto Mode 분류기 오버헤드 {tok} 토큰 — 규칙 단순화 권장".format(
                tok=am["overhead_tokens"]
            ),
            "current_value": am["overhead_tokens"],
            "proposed_action": "Auto Mode environment + 핵심 deny만 유지, 나머지 제거",
            "field": "permission_strategy.auto_mode.simplify",
            "proposed_value": True,
        })

    if am.get("enabled_sessions", 0) == 0 and analysis.get("total_sessions", 0) > 5:
        proposals.append({
            "id": "am-enable-evaluation",
            "priority": "low",
            "area": "auto_mode",
            "description": "Auto Mode 미사용 (세션 {n}개) — 도입 적합성 평가 권장".format(
                n=analysis["total_sessions"]
            ),
            "current_value": None,
            "proposed_action": "/harness auto-mode로 적합성 평가 실행",
            "field": "permission_strategy.auto_mode.enabled",
            "proposed_value": "evaluate",
        })

    # --- Scheduling proposals ---
    sched = analysis.get("scheduling", {})
    if sched.get("cost_efficiency") == "inefficient":
        proposals.append({
            "id": "sched-optimize-loop",
            "priority": "medium",
            "area": "scheduling",
            "description": "/loop 토큰/실행 {t} — 비효율적".format(t=sched["tokens_per_execution"]),
            "current_value": sched["tokens_per_execution"],
            "proposed_action": "/loop 간격 증가 또는 프롬프트 구체화",
            "field": "scheduling.loop_interval_min",
            "proposed_value": 15,
        })

    # --- Background agent proposals ---
    bg = analysis.get("background_agents", {})
    if bg.get("completion_rate_pct", 100) < THRESHOLDS["bg_low_completion_rate"] and bg.get("sessions_with_agents", 0) > 0:
        proposals.append({
            "id": "bg-improve-completion",
            "priority": "medium",
            "area": "parallel_strategy",
            "description": "배경 에이전트 완료율 {pct}% — 태스크 분할 검토".format(
                pct=bg["completion_rate_pct"]
            ),
            "current_value": bg["completion_rate_pct"],
            "proposed_action": "에이전트 태스크를 작은 단위로 분리",
            "field": "parallel_strategy.agent_task_size",
            "proposed_value": "small",
        })

    return proposals


# ---------------------------------------------------------------------------
# Apply proposals (non-destructive)
# ---------------------------------------------------------------------------


def apply_proposals(project_id: str, proposals: list[dict], dry_run: bool) -> list[dict]:
    """Apply proposals to the profile (or preview in dry-run mode).
    Returns list of applied/previewed proposals with status."""
    profile_path = Path(REGISTRY_DIR) / "profiles" / "custom" / f"{project_id}.json"

    results = []
    for p in proposals:
        entry = {
            "id": p["id"],
            "area": p["area"],
            "description": p["description"],
            "proposed_value": p["proposed_value"],
            "status": "preview" if dry_run else "proposed",
        }
        results.append(entry)

    if dry_run:
        return results

    # Save proposals to registry for human review
    proposals_dir = Path(REGISTRY_DIR) / "learner-proposals" / project_id
    proposals_dir.mkdir(parents=True, exist_ok=True)

    from datetime import datetime, timezone

    ts = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    proposal_file = proposals_dir / f"{ts}.json"
    with open(proposal_file, "w") as f:
        json.dump({"proposals": results, "timestamp": ts, "project_id": project_id}, f, ensure_ascii=False, indent=2)

    for r in results:
        r["status"] = "saved"
        r["proposal_file"] = str(proposal_file)

    return results


# ---------------------------------------------------------------------------
# Text output
# ---------------------------------------------------------------------------


def format_text(proposals: list[dict], project_id: str) -> str:
    """Format proposals as human-readable text."""
    if not proposals:
        return f"프로파일 업데이트 제안 없음 (project: {project_id})"

    lines = [f"=== 프로파일 업데이트 제안: {project_id} ===", ""]

    for i, p in enumerate(proposals, 1):
        status = p.get("status", "")
        lines.append(f"{i}. [{p['area']}] {p['description']}")
        lines.append(f"   제안값: {json.dumps(p['proposed_value'], ensure_ascii=False)}")
        lines.append(f"   상태: {status}")
        if "proposal_file" in p:
            lines.append(f"   파일: {p['proposal_file']}")
        lines.append("")

    lines.append(f"총 {len(proposals)}개 제안. 적용하려면 /harness propagate로 전파하세요.")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])
    analysis = load_analysis(args["project_id"], args["analysis_file"])
    profile = load_profile(args["project_id"])
    proposals = generate_proposals(analysis, profile)
    results = apply_proposals(args["project_id"], proposals, args["dry_run"])

    if args["json_output"]:
        print(json.dumps({"project_id": args["project_id"], "proposals": results}, ensure_ascii=False, indent=2))
    else:
        print(format_text(results, args["project_id"]))


if __name__ == "__main__":
    main()
