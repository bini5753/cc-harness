#!/bin/sh
# test-context-budget.sh — Smoke tests for context-budget.py

SCRIPT="$(dirname "$0")/../core/context-budget.py"
PASSED=0
FAILED=0

# Helper: compare two floats within a given tolerance
# Usage: float_near ACTUAL EXPECTED TOLERANCE
float_near() {
    python3 -c "
actual = float('$1')
expected = float('$2')
tolerance = float('$3')
ok = abs(actual - expected) <= tolerance
exit(0 if ok else 1)
"
}

# ---------------------------------------------------------------------------
# Test 1: 200K context, well within budget
# context_window=200000, claude_md=1500, rules=800, mcp=3000, skill_desc=500
# total_persistent = 1500+800+3000+500 = 5800
# pct = 5800/200000*100 = 2.9
# ---------------------------------------------------------------------------
echo "Test 1: within budget (200K context)"
OUTPUT1=$(python3 "$SCRIPT" \
    --context-window 200000 \
    --claude-md-tokens 1500 \
    --rules-tokens 800 \
    --mcp-tokens 3000 \
    --skill-desc-tokens 500)

PCT1=$(python3 -c "import sys,json; d=json.loads('''$OUTPUT1'''); print(d['total_persistent_pct'])")

if float_near "$PCT1" "2.9" "0.1"; then
    echo "  PASS: total_persistent_pct = $PCT1 (expected ~2.9)"
    PASSED=$((PASSED + 1))
else
    echo "  FAIL: total_persistent_pct = $PCT1 (expected ~2.9 ±0.1)"
    FAILED=$((FAILED + 1))
fi

# ---------------------------------------------------------------------------
# Test 2: 1M context, well within budget
# context_window=1000000, claude_md=2000, rules=1000, mcp=5000, skill_desc=1000
# total_persistent = 2000+1000+5000+1000 = 9000
# pct = 9000/1000000*100 = 0.9
# ---------------------------------------------------------------------------
echo "Test 2: within budget (1M context)"
OUTPUT2=$(python3 "$SCRIPT" \
    --context-window 1000000 \
    --claude-md-tokens 2000 \
    --rules-tokens 1000 \
    --mcp-tokens 5000 \
    --skill-desc-tokens 1000)

PCT2=$(python3 -c "import sys,json; d=json.loads('''$OUTPUT2'''); print(d['total_persistent_pct'])")

if float_near "$PCT2" "0.9" "0.1"; then
    echo "  PASS: total_persistent_pct = $PCT2 (expected ~0.9)"
    PASSED=$((PASSED + 1))
else
    echo "  FAIL: total_persistent_pct = $PCT2 (expected ~0.9 ±0.1)"
    FAILED=$((FAILED + 1))
fi

# ---------------------------------------------------------------------------
# Test 3: 200K context, over budget — expect warnings
# context_window=200000, claude_md=8000, rules=5000, mcp=12000, skill_desc=2000
# total_persistent = 8000+5000+12000+2000 = 27000
# pct = 27000/200000*100 = 13.5 (over 10% limit)
# ---------------------------------------------------------------------------
echo "Test 3: over budget — expect warnings"
OUTPUT3=$(python3 "$SCRIPT" \
    --context-window 200000 \
    --claude-md-tokens 8000 \
    --rules-tokens 5000 \
    --mcp-tokens 12000 \
    --skill-desc-tokens 2000)

WARN_COUNT=$(python3 -c "import sys,json; d=json.loads('''$OUTPUT3'''); print(len(d['warnings']))")

if [ "$WARN_COUNT" -gt 0 ]; then
    echo "  PASS: warnings count = $WARN_COUNT (expected > 0)"
    PASSED=$((PASSED + 1))
else
    echo "  FAIL: warnings count = $WARN_COUNT (expected > 0)"
    FAILED=$((FAILED + 1))
fi

# ---------------------------------------------------------------------------
echo ""
echo "Results: $PASSED passed, $FAILED failed"

if [ "$FAILED" -gt 0 ]; then
    exit 1
fi
exit 0
