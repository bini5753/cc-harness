#!/usr/bin/env python3
"""cc-harness 템플릿 상속 체인 해석기.

base.json → type.json → custom.json → user-overrides 순으로 딥 머지.
사용자 오버라이드는 항상 최우선 보존.

Usage:
    template-resolver.py resolve --base PATH --type PATH [--custom PATH] [--user-overrides PATH]
    template-resolver.py validate-chain --base PATH --type PATH [--custom PATH]
"""

import argparse
import json
import sys
from pathlib import Path


def deep_merge(base: dict, override: dict) -> dict:
    """Deep merge two dicts. override wins for scalars and arrays. Objects merge recursively."""
    result = base.copy()
    for key, value in override.items():
        if key in result and isinstance(result[key], dict) and isinstance(value, dict):
            result[key] = deep_merge(result[key], value)
        else:
            result[key] = value
    return result


def resolve_chain(base_path, type_path, custom_path=None, user_overrides_path=None):
    """Resolve inheritance chain by deep-merging in order."""
    # Load base
    with open(base_path) as f:
        result = json.load(f)

    # Merge type
    with open(type_path) as f:
        type_data = json.load(f)
    result = deep_merge(result, type_data)

    # Merge custom (if provided)
    if custom_path and Path(custom_path).exists():
        with open(custom_path) as f:
            custom_data = json.load(f)
        result = deep_merge(result, custom_data)

    # Apply user overrides LAST (always wins)
    if user_overrides_path and Path(user_overrides_path).exists():
        with open(user_overrides_path) as f:
            user_data = json.load(f)
        result = deep_merge(result, user_data)

    return result


def validate_chain(base_path, type_path, custom_path=None):
    """Validate inheritance chain integrity."""
    errors = []

    # Check base exists and is valid JSON
    for label, path in [("base", base_path), ("type", type_path)]:
        p = Path(path)
        if not p.exists():
            errors.append(f"{label} file not found: {path}")
            continue
        try:
            with open(p) as f:
                data = json.load(f)
        except json.JSONDecodeError as e:
            errors.append(f"{label} file invalid JSON: {e}")
            continue

        # Check inherits field (type should reference base)
        if label == "type" and "inherits" in data:
            expected_base = Path(base_path).stem
            if data["inherits"] != expected_base and data["inherits"] != Path(base_path).name:
                errors.append(f"type.inherits='{data['inherits']}' does not match base '{expected_base}'")

    if custom_path:
        p = Path(custom_path)
        if not p.exists():
            errors.append(f"custom file not found: {custom_path}")
        else:
            try:
                with open(p) as f:
                    json.load(f)
            except json.JSONDecodeError as e:
                errors.append(f"custom file invalid JSON: {e}")

    return {"valid": len(errors) == 0, "errors": errors}


def main():
    parser = argparse.ArgumentParser(
        description="cc-harness template inheritance chain resolver"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    # resolve subcommand
    resolve_parser = subparsers.add_parser(
        "resolve", help="Deep-merge JSON files in inheritance order"
    )
    resolve_parser.add_argument("--base", required=True, help="Path to base template")
    resolve_parser.add_argument("--type", required=True, help="Path to type template")
    resolve_parser.add_argument("--custom", default=None, help="Path to custom template")
    resolve_parser.add_argument(
        "--user-overrides", default=None, help="Path to user overrides (always wins)"
    )

    # validate-chain subcommand
    validate_parser = subparsers.add_parser(
        "validate-chain", help="Validate inheritance chain integrity"
    )
    validate_parser.add_argument("--base", required=True, help="Path to base template")
    validate_parser.add_argument("--type", required=True, help="Path to type template")
    validate_parser.add_argument("--custom", default=None, help="Path to custom template")

    args = parser.parse_args()

    if args.command == "resolve":
        try:
            result = resolve_chain(
                args.base, args.type, args.custom, args.user_overrides
            )
            json.dump(result, sys.stdout, indent=2, ensure_ascii=False)
            sys.stdout.write("\n")
        except FileNotFoundError as e:
            print(json.dumps({"error": str(e)}), file=sys.stderr)
            sys.exit(1)
        except json.JSONDecodeError as e:
            print(json.dumps({"error": f"Invalid JSON: {e}"}), file=sys.stderr)
            sys.exit(1)

    elif args.command == "validate-chain":
        result = validate_chain(args.base, args.type, args.custom)
        json.dump(result, sys.stdout, indent=2, ensure_ascii=False)
        sys.stdout.write("\n")
        if not result["valid"]:
            sys.exit(1)


if __name__ == "__main__":
    main()
