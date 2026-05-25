#!/bin/sh
# test-cost-tracker.sh — Smoke tests for cost-tracker.py

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/core/cost-tracker.py"
PASS=0
FAIL=0

assert_approx() {
    label="$1"
    actual="$2"
    expected="$3"
    tolerance="$4"

    # Use awk for floating-point comparison
    result=$(awk -v a="$actual" -v e="$expected" -v t="$tolerance" 'BEGIN {
        diff = a - e
        if (diff < 0) diff = -diff
        if (diff <= t) print "ok"
        else print "fail"
    }')

    if [ "$result" = "ok" ]; then
        echo "PASS: $label (got $actual, expected ~$expected ±$tolerance)"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $label (got $actual, expected ~$expected ±$tolerance)"
        FAIL=$((FAIL + 1))
    fi
}

# Test 1: Opus, 50K input, 10K output
# 50000*15/1M + 10000*75/1M = 0.75 + 0.75 = $1.50
output=$(python3 "$SCRIPT" calculate --model opus --input-tokens 50000 --output-tokens 10000)
total=$(echo "$output" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
assert_approx "Test 1: Opus 50K input 10K output" "$total" "1.50" "0.01"

# Test 2: Sonnet, 100K input, 20K output
# 100000*3/1M + 20000*15/1M = 0.30 + 0.30 = $0.60
output=$(python3 "$SCRIPT" calculate --model sonnet --input-tokens 100000 --output-tokens 20000)
total=$(echo "$output" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
assert_approx "Test 2: Sonnet 100K input 20K output" "$total" "0.60" "0.01"

# Test 3: Opus, 50K input, 10K output, 30K cache-hit
# input: (50000-30000)*15/1M + 30000*15*0.1/1M = 0.30 + 0.045 = 0.345
# output: 10000*75/1M = 0.75
# total = 1.095
output=$(python3 "$SCRIPT" calculate --model opus --input-tokens 50000 --output-tokens 10000 --cache-hit-tokens 30000)
total=$(echo "$output" | python3 -c "import sys,json; print(json.load(sys.stdin)['total_cost_usd'])")
assert_approx "Test 3: Opus 50K input 10K output 30K cache-hit" "$total" "1.095" "0.01"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
