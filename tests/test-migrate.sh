#!/bin/sh
# test-migrate.sh - Smoke tests for core/migrate.py

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MIGRATE="$SCRIPT_DIR/../core/migrate.py"

PASS=0
FAIL=0

pass() {
    PASS=$((PASS + 1))
    printf "  PASS: %s\n" "$1"
}

fail() {
    FAIL=$((FAIL + 1))
    printf "  FAIL: %s\n" "$1"
}

cleanup() {
    rm -rf "$TEST_REGISTRY"
}

# ---------------------------------------------------------------------------
# Test 1: Current version = 1.0.0 → check returns "up_to_date"
# ---------------------------------------------------------------------------
printf "Test 1: check with version 1.0.0 returns up_to_date\n"
TEST_REGISTRY=$(mktemp -d)
mkdir -p "$TEST_REGISTRY/snapshots"
cat > "$TEST_REGISTRY/schema-version.json" << 'EOF'
{"schema_version": "1.0.0", "created_at": "2026-04-03T00:00:00Z", "last_migrated_at": null, "harness_version": "0.1.0"}
EOF

OUTPUT=$(python3 "$MIGRATE" check --registry-dir "$TEST_REGISTRY")
STATUS=$(printf '%s' "$OUTPUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status',''))")

if [ "$STATUS" = "up_to_date" ]; then
    pass "check with 1.0.0 returns up_to_date (got: $STATUS)"
else
    fail "check with 1.0.0 should return up_to_date, got: $STATUS (output: $OUTPUT)"
fi

cleanup

# ---------------------------------------------------------------------------
# Test 2: Current version = 0.9.0 → check returns "migration_needed"
# ---------------------------------------------------------------------------
printf "Test 2: check with version 0.9.0 returns migration_needed\n"
TEST_REGISTRY=$(mktemp -d)
mkdir -p "$TEST_REGISTRY/snapshots"
cat > "$TEST_REGISTRY/schema-version.json" << 'EOF'
{"schema_version": "0.9.0", "created_at": "2026-04-03T00:00:00Z", "last_migrated_at": null, "harness_version": "0.1.0"}
EOF

OUTPUT=$(python3 "$MIGRATE" check --registry-dir "$TEST_REGISTRY")
STATUS=$(printf '%s' "$OUTPUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status',''))")

if [ "$STATUS" = "migration_needed" ]; then
    pass "check with 0.9.0 returns migration_needed (got: $STATUS)"
else
    fail "check with 0.9.0 should return migration_needed, got: $STATUS (output: $OUTPUT)"
fi

cleanup

# ---------------------------------------------------------------------------
# Test 3: Run migration on 0.9.0 → creates snapshot, updates version to 1.0.0
# ---------------------------------------------------------------------------
printf "Test 3: run migration on 0.9.0 creates snapshot and updates version to 1.0.0\n"
TEST_REGISTRY=$(mktemp -d)
mkdir -p "$TEST_REGISTRY/snapshots"
mkdir -p "$TEST_REGISTRY/guardrails"
mkdir -p "$TEST_REGISTRY/projects"
cat > "$TEST_REGISTRY/schema-version.json" << 'EOF'
{"schema_version": "0.9.0", "created_at": "2026-04-03T00:00:00Z", "last_migrated_at": null, "harness_version": "0.1.0"}
EOF

OUTPUT=$(python3 "$MIGRATE" run --registry-dir "$TEST_REGISTRY")
RUN_STATUS=$(printf '%s' "$OUTPUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('status',''))")
NEW_VERSION=$(python3 -c "import json; d=json.load(open('$TEST_REGISTRY/schema-version.json')); print(d.get('schema_version',''))")
SNAPSHOT_COUNT=$(ls "$TEST_REGISTRY/snapshots/" 2>/dev/null | wc -l | tr -d ' ')

TEST3_PASS=1

if [ "$RUN_STATUS" != "migrated" ]; then
    fail "run migration: expected status=migrated, got: $RUN_STATUS (output: $OUTPUT)"
    TEST3_PASS=0
fi

if [ "$NEW_VERSION" != "1.0.0" ]; then
    fail "run migration: expected new version=1.0.0, got: $NEW_VERSION"
    TEST3_PASS=0
fi

if [ "$SNAPSHOT_COUNT" -lt 1 ] 2>/dev/null; then
    fail "run migration: expected at least 1 snapshot, got: $SNAPSHOT_COUNT"
    TEST3_PASS=0
fi

if [ "$TEST3_PASS" = "1" ]; then
    pass "run migration: status=migrated, version=1.0.0, snapshot_count=$SNAPSHOT_COUNT"
fi

cleanup

# ---------------------------------------------------------------------------
# Results
# ---------------------------------------------------------------------------
printf "\nResults: %d passed, %d failed\n" "$PASS" "$FAIL"

if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
exit 0
