#!/usr/bin/env python3
"""
context/tool-efficiency.py — Tool usage efficiency analyzer for cc-harness.

Analyzes tool call patterns from session metrics to identify:
- Overused tools consuming excessive context
- Redundant tool calls (same tool, same args in sequence)
- Tools that could be replaced with more efficient alternatives
- MCP tools vs CLI efficiency comparison
- Deferred Tool Search usage patterns

Usage:
    python3 context/tool-efficiency.py <project_id> [--json] [--days N]
    python3 context/tool-efficiency.py <project_id> --top N
    python3 context/tool-efficiency.py <project_id> --recommend
"""

import json
import os
import sys
from collections import Counter, defaultdict
from datetime import datetime, timedelta
from pathlib import Path

HARNESS_REGISTRY_DIR = os.environ.get(
    "HARNESS_REGISTRY_DIR",
    os.path.expanduser("~/.claude/harness-registry"),
)

# Tool context cost estimates (tokens per invocation, approximate)
TOOL_CONTEXT_COSTS = {
    "Read": 500,
    "Write": 800,
    "Edit": 400,
    "Bash": 600,
    "Glob": 200,
    "Grep": 300,
    "Agent": 2000,
    "WebSearch": 1500,
    "WebFetch": 1200,
    "NotebookEdit": 600,
}

# Efficiency recommendations
TOOL_ALTERNATIVES = {
    "Bash(cat *)": "Use Read tool instead of cat",
    "Bash(grep *)": "Use Grep tool instead of grep/rg",
    "Bash(find *)": "Use Glob tool instead of find",
    "Bash(head *)": "Use Read tool with limit instead of head",
    "Bash(tail *)": "Use Read tool with offset instead of tail",
    "Bash(sed *)": "Use Edit tool instead of sed for file editing",
    "Bash(echo * > *)": "Use Write tool instead of echo redirection",
}


def load_metrics(project_id, days=30):
    """Load session metrics for a project."""
    metrics_dir = os.path.join(HARNESS_REGISTRY_DIR, "metrics", project_id)
    if not os.path.isdir(metrics_dir):
        return []

    entries = []
    cutoff = datetime.utcnow() - timedelta(days=days)

    for fname in sorted(os.listdir(metrics_dir)):
        if not fname.endswith(".jsonl"):
            continue
        # Parse date from filename (YYYY-MM-DD.jsonl)
        try:
            file_date = datetime.strptime(fname.replace(".jsonl", ""), "%Y-%m-%d")
            if file_date < cutoff:
                continue
        except ValueError:
            continue

        fpath = os.path.join(metrics_dir, fname)
        try:
            with open(fpath) as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        entry = json.loads(line)
                        entries.append(entry)
                    except json.JSONDecodeError:
                        continue
        except IOError:
            continue

    return entries


def extract_tool_calls(entries):
    """Extract tool call data from metric entries."""
    tool_calls = []
    for entry in entries:
        tools = entry.get("tool_calls", entry.get("tools", []))
        if isinstance(tools, list):
            tool_calls.extend(tools)
        elif isinstance(tools, dict):
            for name, count in tools.items():
                for _ in range(count if isinstance(count, int) else 1):
                    tool_calls.append({"name": name})
    return tool_calls


def analyze_frequency(tool_calls):
    """Analyze tool call frequency."""
    counter = Counter()
    for tc in tool_calls:
        name = tc.get("name", tc.get("tool", "unknown"))
        counter[name] += 1
    return dict(counter.most_common())


def analyze_redundancy(tool_calls):
    """Detect potentially redundant consecutive calls."""
    redundant = []
    prev = None
    streak = 0
    for tc in tool_calls:
        key = (tc.get("name", ""), json.dumps(tc.get("input", {}), sort_keys=True))
        if key == prev:
            streak += 1
        else:
            if streak >= 2 and prev:
                redundant.append(
                    {
                        "tool": prev[0],
                        "consecutive_count": streak + 1,
                    }
                )
            streak = 0
        prev = key
    if streak >= 2 and prev:
        redundant.append({"tool": prev[0], "consecutive_count": streak + 1})
    return redundant


def analyze_context_cost(frequency):
    """Estimate context token cost by tool."""
    costs = {}
    total = 0
    for tool, count in frequency.items():
        base_name = tool.split("(")[0] if "(" in tool else tool
        per_call = TOOL_CONTEXT_COSTS.get(base_name, 400)
        cost = per_call * count
        costs[tool] = {"calls": count, "est_tokens": cost, "per_call": per_call}
        total += cost
    return {"tools": costs, "total_est_tokens": total}


def generate_recommendations(frequency, redundancy):
    """Generate efficiency improvement recommendations."""
    recs = []

    # Check for inefficient tool usage patterns
    for tool_pattern, suggestion in TOOL_ALTERNATIVES.items():
        for tool_name in frequency:
            if tool_name.startswith(tool_pattern.split("*")[0]):
                recs.append(
                    {
                        "type": "alternative_available",
                        "tool": tool_name,
                        "suggestion": suggestion,
                        "priority": "high",
                    }
                )

    # Check for redundant calls
    for r in redundancy:
        recs.append(
            {
                "type": "redundant_calls",
                "tool": r["tool"],
                "suggestion": f"{r['tool']} called {r['consecutive_count']} times consecutively with same input",
                "priority": "medium",
            }
        )

    # Check for excessive Agent tool usage
    agent_count = frequency.get("Agent", 0)
    if agent_count > 10:
        recs.append(
            {
                "type": "overuse",
                "tool": "Agent",
                "suggestion": f"Agent tool called {agent_count} times. Consider using direct tools for simple tasks",
                "priority": "medium",
            }
        )

    return recs


def main():
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print(__doc__.strip())
        sys.exit(0)

    project_id = args[0]
    as_json = "--json" in args
    recommend = "--recommend" in args

    days = 30
    if "--days" in args:
        idx = args.index("--days")
        if idx + 1 < len(args):
            try:
                days = int(args[idx + 1])
            except ValueError:
                pass

    top_n = None
    if "--top" in args:
        idx = args.index("--top")
        if idx + 1 < len(args):
            try:
                top_n = int(args[idx + 1])
            except ValueError:
                top_n = 10

    entries = load_metrics(project_id, days)
    tool_calls = extract_tool_calls(entries)
    frequency = analyze_frequency(tool_calls)
    redundancy = analyze_redundancy(tool_calls)
    cost_analysis = analyze_context_cost(frequency)
    recommendations = generate_recommendations(frequency, redundancy)

    if top_n:
        frequency = dict(list(frequency.items())[:top_n])

    result = {
        "project_id": project_id,
        "period_days": days,
        "total_sessions": len(entries),
        "total_tool_calls": len(tool_calls),
        "frequency": frequency,
        "redundancy": redundancy,
        "context_cost": cost_analysis,
        "recommendations": recommendations if recommend else [],
    }

    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(f"Tool Efficiency Report: {project_id} ({days} days)")
        print(f"  Sessions: {len(entries)}, Tool calls: {len(tool_calls)}")
        print()
        if frequency:
            print("  Top tools:")
            for tool, count in list(frequency.items())[:10]:
                est = cost_analysis["tools"].get(tool, {}).get("est_tokens", 0)
                print(f"    {tool}: {count} calls (~{est} tokens)")
        if redundancy:
            print()
            print("  Redundant patterns:")
            for r in redundancy:
                print(f"    {r['tool']}: {r['consecutive_count']} consecutive identical calls")
        if recommend and recommendations:
            print()
            print("  Recommendations:")
            for rec in recommendations:
                print(f"    [{rec['priority'].upper()}] {rec['suggestion']}")

    sys.exit(0)


if __name__ == "__main__":
    main()
