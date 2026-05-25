#!/bin/sh
# Smoke tests for core/template-resolver.py
# Usage: sh tests/test-template-resolver.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RESOLVER="$PROJECT_ROOT/core/template-resolver.py"

PASSED=0
FAILED=0

fail() {
  echo "  FAIL: $1"
  FAILED=$((FAILED + 1))
}

pass() {
  echo "  PASS: $1"
  PASSED=$((PASSED + 1))
}

# --- Setup temp dir with fixture files ---
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

cat > "$TMPDIR/base.json" <<'EOF'
{"version":"1.0.0","context_budget":{"max_pct":10},"permission_profile":{"default_mode":"acceptEdits","allow":["Read"]},"hooks":{"required":["PostCompact"]}}
EOF

cat > "$TMPDIR/type.json" <<'EOF'
{"inherits":"base","project_type":"web-frontend","permission_profile":{"default_mode":"auto","allow":["Read","Write"]},"scheduling":{"loop_min":5}}
EOF

cat > "$TMPDIR/custom.json" <<'EOF'
{"inherits":"web-frontend","project_id":"my-app","scheduling":{"loop_min":10}}
EOF

cat > "$TMPDIR/user-overrides.json" <<'EOF'
{"permission_profile":{"default_mode":"manual"}}
EOF

# -------------------------------------------------------
echo "Test 1: Base -> Type merge"
OUT=$(python3 "$RESOLVER" resolve --base "$TMPDIR/base.json" --type "$TMPDIR/type.json")

# permission_profile.default_mode should be "auto"
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['permission_profile']['default_mode'])")
[ "$VAL" = "auto" ] && pass "default_mode=auto" || fail "default_mode expected auto, got $VAL"

# permission_profile.allow should be ["Read","Write"] (array replaced)
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.dumps(json.load(sys.stdin)['permission_profile']['allow']))")
[ "$VAL" = '["Read", "Write"]' ] && pass "allow=[Read,Write]" || fail "allow expected [Read,Write], got $VAL"

# context_budget.max_pct should be 10
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['context_budget']['max_pct'])")
[ "$VAL" = "10" ] && pass "max_pct=10" || fail "max_pct expected 10, got $VAL"

# hooks.required should include PostCompact
VAL=$(echo "$OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print('PostCompact' in d['hooks']['required'])")
[ "$VAL" = "True" ] && pass "hooks.required has PostCompact" || fail "hooks.required missing PostCompact"

# -------------------------------------------------------
echo "Test 2: Full chain merge (base -> type -> custom)"
OUT=$(python3 "$RESOLVER" resolve --base "$TMPDIR/base.json" --type "$TMPDIR/type.json" --custom "$TMPDIR/custom.json")

# scheduling.loop_min should be 10
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['scheduling']['loop_min'])")
[ "$VAL" = "10" ] && pass "loop_min=10" || fail "loop_min expected 10, got $VAL"

# project_id should be my-app
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['project_id'])")
[ "$VAL" = "my-app" ] && pass "project_id=my-app" || fail "project_id expected my-app, got $VAL"

# permission_profile.default_mode still auto
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['permission_profile']['default_mode'])")
[ "$VAL" = "auto" ] && pass "default_mode still auto" || fail "default_mode expected auto, got $VAL"

# -------------------------------------------------------
echo "Test 3: User override always wins"
OUT=$(python3 "$RESOLVER" resolve --base "$TMPDIR/base.json" --type "$TMPDIR/type.json" --custom "$TMPDIR/custom.json" --user-overrides "$TMPDIR/user-overrides.json")

# permission_profile.default_mode should be "manual"
VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['permission_profile']['default_mode'])")
[ "$VAL" = "manual" ] && pass "user override default_mode=manual" || fail "default_mode expected manual, got $VAL"

# -------------------------------------------------------
echo "Test 4: validate-chain"
OUT=$(python3 "$RESOLVER" validate-chain --base "$TMPDIR/base.json" --type "$TMPDIR/type.json")

VAL=$(echo "$OUT" | python3 -c "import sys,json; print(json.load(sys.stdin)['valid'])")
[ "$VAL" = "True" ] && pass "validate-chain valid=True" || fail "validate-chain expected valid=True, got $VAL"

# -------------------------------------------------------
echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ] || exit 1
