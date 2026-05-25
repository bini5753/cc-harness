#!/usr/bin/env python3
"""
context-budget.py — Calculate context window budget usage and flag violations.
"""

import argparse
import json
import sys


# Budget limits as percentages of context window
LIMITS = {
    "claude_md_plus_rules": 5.0,   # CLAUDE.md + rules combined
    "mcp_schemas": 5.0,             # MCP tool schemas
    "total_persistent": 10.0,       # All persistent tokens combined
    "harness_self": 3.0,            # command_desc + skill_desc
}


def parse_args():
    parser = argparse.ArgumentParser(
        description="Calculate context window budget usage."
    )
    parser.add_argument("--context-window", type=int, required=True,
                        help="Total context window size in tokens")
    parser.add_argument("--claude-md-tokens", type=int, required=True,
                        help="Tokens used by CLAUDE.md")
    parser.add_argument("--rules-tokens", type=int, required=True,
                        help="Tokens used by rules files")
    parser.add_argument("--mcp-tokens", type=int, required=True,
                        help="Tokens used by MCP schemas")
    parser.add_argument("--skill-desc-tokens", type=int, required=True,
                        help="Tokens used by skill descriptions")
    parser.add_argument("--auto-memory-tokens", type=int, default=0,
                        help="Tokens used by auto-memory (optional)")
    parser.add_argument("--command-desc-tokens", type=int, default=0,
                        help="Tokens used by command descriptions (optional)")
    return parser.parse_args()


def pct(tokens, context_window):
    """Round tokens/context_window*100 to 2 decimal places."""
    return round(tokens / context_window * 100, 2)


def main():
    args = parse_args()
    cw = args.context_window

    if cw <= 0:
        print(json.dumps({"error": "context-window must be > 0"}))
        sys.exit(1)

    claude_md_tokens = args.claude_md_tokens
    rules_tokens = args.rules_tokens
    mcp_tokens = args.mcp_tokens
    skill_desc_tokens = args.skill_desc_tokens
    auto_memory_tokens = args.auto_memory_tokens
    command_desc_tokens = args.command_desc_tokens

    # Build components dict
    components = {
        "claude_md": {
            "tokens": claude_md_tokens,
            "pct": pct(claude_md_tokens, cw),
        },
        "rules": {
            "tokens": rules_tokens,
            "pct": pct(rules_tokens, cw),
        },
        "mcp": {
            "tokens": mcp_tokens,
            "pct": pct(mcp_tokens, cw),
        },
        "skill_desc": {
            "tokens": skill_desc_tokens,
            "pct": pct(skill_desc_tokens, cw),
        },
        "auto_memory": {
            "tokens": auto_memory_tokens,
            "pct": pct(auto_memory_tokens, cw),
        },
        "command_desc": {
            "tokens": command_desc_tokens,
            "pct": pct(command_desc_tokens, cw),
        },
    }

    # Derived metrics
    claude_md_plus_rules_tokens = claude_md_tokens + rules_tokens
    claude_md_plus_rules_pct = pct(claude_md_plus_rules_tokens, cw)

    mcp_schemas_pct = pct(mcp_tokens, cw)

    harness_self_tokens = command_desc_tokens + skill_desc_tokens
    harness_self_pct = pct(harness_self_tokens, cw)

    total_persistent_tokens = (
        claude_md_tokens
        + rules_tokens
        + mcp_tokens
        + skill_desc_tokens
        + auto_memory_tokens
        + command_desc_tokens
    )
    total_persistent_pct = pct(total_persistent_tokens, cw)

    available_for_work_pct = round(100.0 - total_persistent_pct, 2)

    # Generate warnings
    warnings = []

    if claude_md_plus_rules_pct > LIMITS["claude_md_plus_rules"]:
        warnings.append(
            f"claude_md_plus_rules is {claude_md_plus_rules_pct}% "
            f"(limit {LIMITS['claude_md_plus_rules']}%). "
            "Reduce CLAUDE.md or rules file size."
        )

    if mcp_schemas_pct > LIMITS["mcp_schemas"]:
        warnings.append(
            f"mcp_schemas is {mcp_schemas_pct}% "
            f"(limit {LIMITS['mcp_schemas']}%). "
            "Remove unused MCP servers or trim tool descriptions."
        )

    if harness_self_pct > LIMITS["harness_self"]:
        warnings.append(
            f"harness_self is {harness_self_pct}% "
            f"(limit {LIMITS['harness_self']}%). "
            "Shorten command or skill descriptions."
        )

    if total_persistent_pct > LIMITS["total_persistent"]:
        warnings.append(
            f"total_persistent is {total_persistent_pct}% "
            f"(limit {LIMITS['total_persistent']}%). "
            "Overall persistent token usage is too high; reduce one or more components."
        )

    status = "over_budget" if warnings else "within_budget"

    result = {
        "context_window": cw,
        "components": components,
        "claude_md_plus_rules_pct": claude_md_plus_rules_pct,
        "mcp_schemas_pct": mcp_schemas_pct,
        "total_persistent_tokens": total_persistent_tokens,
        "total_persistent_pct": total_persistent_pct,
        "harness_self_pct": harness_self_pct,
        "available_for_work_pct": available_for_work_pct,
        "warnings": warnings,
        "status": status,
    }

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
