#!/usr/bin/env python3
"""guardrail-resolver.py — CLI utility for querying guardrail rules from the Harness Registry."""

import argparse
import json
import os
import re
import sys


def load_rules(registry_dir: str) -> list:
    """Load and merge all guardrail rules from the registry directory."""
    rules = []

    # 1. Load global-rules.json
    global_path = os.path.join(registry_dir, "guardrails", "global-rules.json")
    if os.path.isfile(global_path):
        try:
            with open(global_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            rules.extend(data.get("rules", []))
        except (json.JSONDecodeError, OSError) as e:
            print(f"Error loading {global_path}: {e}", file=sys.stderr)
            sys.exit(1)

    # 2. Load type-rules/*.json
    type_rules_dir = os.path.join(registry_dir, "guardrails", "type-rules")
    if os.path.isdir(type_rules_dir):
        for filename in sorted(os.listdir(type_rules_dir)):
            if filename.endswith(".json"):
                path = os.path.join(type_rules_dir, filename)
                try:
                    with open(path, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    rules.extend(data.get("rules", []))
                except (json.JSONDecodeError, OSError) as e:
                    print(f"Error loading {path}: {e}", file=sys.stderr)
                    sys.exit(1)

    # 3. Load custom-rules/*.json
    custom_rules_dir = os.path.join(registry_dir, "guardrails", "custom-rules")
    if os.path.isdir(custom_rules_dir):
        for filename in sorted(os.listdir(custom_rules_dir)):
            if filename.endswith(".json"):
                path = os.path.join(custom_rules_dir, filename)
                try:
                    with open(path, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    rules.extend(data.get("rules", []))
                except (json.JSONDecodeError, OSError) as e:
                    print(f"Error loading {path}: {e}", file=sys.stderr)
                    sys.exit(1)

    return rules


def cmd_list(args) -> None:
    """Output all rules as a JSON array."""
    rules = load_rules(args.registry_dir)
    print(json.dumps(rules, ensure_ascii=False, indent=2))


def cmd_match(args) -> None:
    """Filter rules by event, severity, and/or matcher regex."""
    rules = load_rules(args.registry_dir)

    filtered = []
    for rule in rules:
        if args.event and rule.get("event") != args.event:
            continue
        if args.severity and rule.get("severity") != args.severity:
            continue
        if args.matcher:
            rule_matcher = rule.get("matcher", "")
            try:
                if not re.search(args.matcher, rule_matcher):
                    continue
            except re.error as e:
                print(f"Invalid regex for --matcher: {e}", file=sys.stderr)
                sys.exit(1)
        filtered.append(rule)

    print(json.dumps(filtered, ensure_ascii=False, indent=2))


def cmd_get(args) -> None:
    """Get a single rule by its ID."""
    rules = load_rules(args.registry_dir)

    for rule in rules:
        if rule.get("id") == args.rule_id:
            print(json.dumps(rule, ensure_ascii=False, indent=2))
            return

    print(f"Rule not found: {args.rule_id}", file=sys.stderr)
    sys.exit(1)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Query guardrail rules from the Harness Registry."
    )
    parser.add_argument(
        "--registry-dir",
        required=True,
        metavar="DIR",
        help="Path to the registry directory containing the guardrails/ folder.",
    )

    subparsers = parser.add_subparsers(dest="command", metavar="COMMAND")
    subparsers.required = True

    # list subcommand
    list_parser = subparsers.add_parser("list", help="Output all rules as a JSON array.")
    list_parser.set_defaults(func=cmd_list)

    # match subcommand
    match_parser = subparsers.add_parser("match", help="Filter rules by event, severity, or matcher.")
    match_parser.add_argument("--event", metavar="EVENT", help="Filter by event name (exact match).")
    match_parser.add_argument("--severity", metavar="SEVERITY", help="Filter by severity (exact match).")
    match_parser.add_argument(
        "--matcher",
        metavar="MATCHER",
        help="Filter by matcher field using regex search.",
    )
    match_parser.set_defaults(func=cmd_match)

    # get subcommand
    get_parser = subparsers.add_parser("get", help="Get a single rule by ID.")
    get_parser.add_argument("rule_id", metavar="RULE_ID", help="The rule ID to retrieve.")
    get_parser.set_defaults(func=cmd_get)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
