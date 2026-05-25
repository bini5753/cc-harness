#!/usr/bin/env python3
"""cost-tracker.py — Token cost calculation for Claude models."""

import argparse
import json
import os
import sys
from datetime import datetime

# Pricing: USD per 1M tokens
PRICING = {
    "opus": {"input": 15.00, "output": 75.00, "context": 1_000_000},
    "sonnet": {"input": 3.00, "output": 15.00, "context": 1_000_000},
    "haiku": {"input": 0.80, "output": 4.00, "context": 200_000},
}

CACHE_HIT_DISCOUNT = 0.10   # cache hit = 10% of input price
BATCH_DISCOUNT = 0.50       # Batch API = 50% off
AUTO_MODE_OVERHEAD = 0.05   # 5% overhead


def calculate_cost(
    model: str,
    input_tokens: int,
    output_tokens: int,
    cache_hit_tokens: int = 0,
    batch: bool = False,
    auto_mode: bool = False,
) -> dict:
    """Calculate token cost for a given model and token counts."""
    model_key = model.lower()
    if model_key not in PRICING:
        raise ValueError(f"Unknown model '{model}'. Valid models: {list(PRICING.keys())}")

    prices = PRICING[model_key]
    input_price = prices["input"]
    output_price = prices["output"]

    # Input cost: normal tokens at full price, cache-hit tokens at 10% of input price
    normal_input_tokens = input_tokens - cache_hit_tokens
    input_cost = (normal_input_tokens * input_price / 1_000_000) + (
        cache_hit_tokens * input_price * CACHE_HIT_DISCOUNT / 1_000_000
    )

    # Output cost
    output_cost = output_tokens * output_price / 1_000_000

    total_cost = input_cost + output_cost

    # Batch discount
    if batch:
        total_cost *= BATCH_DISCOUNT

    # Auto mode overhead
    auto_mode_cost = 0.0
    if auto_mode:
        auto_mode_cost = total_cost * AUTO_MODE_OVERHEAD
        total_cost += auto_mode_cost

    return {
        "model": model_key,
        "tokens": {
            "input": input_tokens,
            "output": output_tokens,
            "cache_hit": cache_hit_tokens,
        },
        "costs": {
            "input_cost_usd": round(input_cost, 4),
            "output_cost_usd": round(output_cost, 4),
            "auto_mode_overhead_usd": round(auto_mode_cost, 4),
        },
        "batch": batch,
        "auto_mode": auto_mode,
        "total_cost_usd": round(total_cost, 4),
    }


def cmd_calculate(args) -> None:
    result = calculate_cost(
        model=args.model,
        input_tokens=args.input_tokens,
        output_tokens=args.output_tokens,
        cache_hit_tokens=args.cache_hit_tokens,
        batch=args.batch,
        auto_mode=args.auto_mode,
    )
    print(json.dumps(result, indent=2))


def cmd_record(args) -> None:
    result = calculate_cost(
        model=args.model,
        input_tokens=args.input_tokens,
        output_tokens=args.output_tokens,
    )

    # Build JSONL record
    record = {
        "timestamp": datetime.utcnow().isoformat() + "Z",
        "project_id": args.project_id,
        **result,
    }

    # Write to metrics/PROJECT_ID/YYYY-MM-DD.jsonl
    date_str = datetime.utcnow().strftime("%Y-%m-%d")
    metrics_dir = os.path.join(args.registry_dir, "metrics", args.project_id)
    os.makedirs(metrics_dir, exist_ok=True)
    jsonl_path = os.path.join(metrics_dir, f"{date_str}.jsonl")

    with open(jsonl_path, "a", encoding="utf-8") as f:
        f.write(json.dumps(record) + "\n")

    record["recorded_to"] = jsonl_path
    print(json.dumps(record, indent=2))


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="cost-tracker",
        description="Calculate and record token costs for Claude models.",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    # --- calculate ---
    calc = subparsers.add_parser("calculate", help="Calculate cost for a token usage.")
    calc.add_argument("--model", required=True, choices=list(PRICING.keys()), help="Model name")
    calc.add_argument("--input-tokens", required=True, type=int, dest="input_tokens")
    calc.add_argument("--output-tokens", required=True, type=int, dest="output_tokens")
    calc.add_argument("--cache-hit-tokens", type=int, default=0, dest="cache_hit_tokens")
    calc.add_argument("--batch", action="store_true", default=False)
    calc.add_argument("--auto-mode", action="store_true", default=False, dest="auto_mode")
    calc.set_defaults(func=cmd_calculate)

    # --- record ---
    rec = subparsers.add_parser("record", help="Calculate cost and append to metrics JSONL.")
    rec.add_argument("--registry-dir", required=True, dest="registry_dir")
    rec.add_argument("--project-id", required=True, dest="project_id")
    rec.add_argument("--model", required=True, choices=list(PRICING.keys()))
    rec.add_argument("--input-tokens", required=True, type=int, dest="input_tokens")
    rec.add_argument("--output-tokens", required=True, type=int, dest="output_tokens")
    rec.set_defaults(func=cmd_record)

    return parser


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()
    try:
        args.func(args)
    except ValueError as e:
        print(json.dumps({"error": str(e)}), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
