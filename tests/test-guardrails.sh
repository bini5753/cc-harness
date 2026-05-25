#!/bin/sh
# test-guardrails.sh — smoke tests for guardrail-resolver.py

RESOLVER="$(cd "$(dirname "$0")/.." && pwd)/core/guardrail-resolver.py"

PASS=0
FAIL=0

# Create a temporary registry directory
TMPDIR="$(mktemp -d)"
GUARDRAILS_DIR="$TMPDIR/guardrails"
mkdir -p "$GUARDRAILS_DIR"

# Write global-rules.json with 5 rules
cat > "$GUARDRAILS_DIR/global-rules.json" << 'EOF'
{"version":"1.0.0","rules":[
  {"id":"R01-context-budget","event":"SessionStart","matcher":"startup","action":"warn","severity":"medium"},
  {"id":"R03-injection-scan","event":"PreToolUse","matcher":".*","action":"block","severity":"critical"},
  {"id":"R05-dangerous-command","event":"PreToolUse","matcher":"Bash","action":"block","severity":"critical"},
  {"id":"R06-auto-mode-config","event":"SessionStart","matcher":"startup","action":"warn","severity":"high"},
  {"id":"R07-loop-budget","event":"PreToolUse","matcher":".*","action":"warn","severity":"medium"}
]}
EOF

run_test() {
    DESCRIPTION="$1"
    EXPECTED="$2"
    ACTUAL="$3"

    if [ "$ACTUAL" = "$EXPECTED" ]; then
        echo "PASS: $DESCRIPTION"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $DESCRIPTION (expected=$EXPECTED, got=$ACTUAL)"
        FAIL=$((FAIL + 1))
    fi
}

# Test 1: list returns 5 rules
COUNT=$(python3 "$RESOLVER" --registry-dir "$TMPDIR" list | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
run_test "list returns 5 rules" "5" "$COUNT"

# Test 2: match --event SessionStart returns 2 rules
COUNT=$(python3 "$RESOLVER" --registry-dir "$TMPDIR" match --event SessionStart | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
run_test "match --event SessionStart returns 2 rules" "2" "$COUNT"

# Test 3: match --severity critical returns 2 rules
COUNT=$(python3 "$RESOLVER" --registry-dir "$TMPDIR" match --severity critical | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")
run_test "match --severity critical returns 2 rules" "2" "$COUNT"

# Cleanup
rm -rf "$TMPDIR"

echo ""
echo "Results: $PASS passed, $FAIL failed"

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
