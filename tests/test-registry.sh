#!/bin/sh
# test-registry.sh — comprehensive smoke tests for core/registry.sh (13 checks)

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

PASS=0
FAIL=0

# Use temp directory
export HARNESS_REGISTRY_DIR=$(mktemp -d)

# Source registry.sh
. "$PROJECT_DIR/core/registry.sh"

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

# ---------------------------------------------------------------------------
# Test 1: Dependency check — check_dependencies should succeed
# ---------------------------------------------------------------------------
if check_dependencies 2>/dev/null; then
    echo "PASS: check_dependencies succeeds (jq + python3 installed)"
    PASS=$((PASS + 1))
else
    echo "FAIL: check_dependencies failed"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 2: Registry init — registry_init then registry_exists should be true
# ---------------------------------------------------------------------------
registry_init 2>/dev/null >/dev/null
if registry_exists; then
    echo "PASS: registry_init creates registry, registry_exists is true"
    PASS=$((PASS + 1))
else
    echo "FAIL: registry_exists returned false after registry_init"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 3: schema-version.json — .schema_version should be "1.0.0"
# ---------------------------------------------------------------------------
SCHEMA_VER="$(registry_read_json "schema-version.json" '.schema_version' | tr -d '"')"
run_test "schema-version.json .schema_version is 1.0.0" "1.0.0" "$SCHEMA_VER"

# ---------------------------------------------------------------------------
# Test 4: current-stack.json — .projects | length should be 0
# ---------------------------------------------------------------------------
PROJ_LEN="$(registry_read_json "current-stack.json" '.projects | length')"
run_test "current-stack.json .projects length is 0" "0" "$PROJ_LEN"

# ---------------------------------------------------------------------------
# Test 5: global-rules.json — .rules | length should be 7
# ---------------------------------------------------------------------------
RULES_LEN="$(registry_read_json "guardrails/global-rules.json" '.rules | length')"
run_test "guardrails/global-rules.json .rules length is 7" "7" "$RULES_LEN"

# ---------------------------------------------------------------------------
# Test 6: Security Policy Store — security/injection-patterns.json .patterns | length > 0
# ---------------------------------------------------------------------------
PATTERNS_LEN="$(registry_read_json "security/injection-patterns.json" '.patterns | length')"
if [ "$PATTERNS_LEN" -gt 0 ] 2>/dev/null; then
    echo "PASS: security/injection-patterns.json .patterns length > 0 (got $PATTERNS_LEN)"
    PASS=$((PASS + 1))
else
    echo "FAIL: security/injection-patterns.json .patterns length is not > 0 (got $PATTERNS_LEN)"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 7: Plan Capability Map — .capabilities.auto_mode should be "team"
# ---------------------------------------------------------------------------
AUTO_MODE="$(registry_read_json "plan-capabilities/capability-map.json" '.capabilities.auto_mode' | tr -d '"')"
run_test "plan-capabilities/capability-map.json .capabilities.auto_mode is team" "team" "$AUTO_MODE"

# ---------------------------------------------------------------------------
# Test 8: Directory structure — all expected subdirectories exist
# ---------------------------------------------------------------------------
_dir_ok=1
for _subdir in \
    projects \
    profiles/defaults \
    profiles/custom \
    scout-history \
    update-queue \
    snapshots \
    metrics \
    security \
    ci-templates/github-actions \
    auto-mode/type-presets \
    schedules/type-presets \
    cloud-tasks/type-presets \
    cloud-tasks/prompt-templates \
    plan-capabilities
do
    if [ ! -d "$HARNESS_REGISTRY_DIR/$_subdir" ]; then
        echo "  MISSING directory: $_subdir"
        _dir_ok=0
    fi
done
if [ "$_dir_ok" -eq 1 ]; then
    echo "PASS: all expected subdirectories exist"
    PASS=$((PASS + 1))
else
    echo "FAIL: one or more expected subdirectories are missing"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 9: Write/read roundtrip — registry_write_locked then registry_read_json
# ---------------------------------------------------------------------------
_test_file="$HARNESS_REGISTRY_DIR/test.json"
registry_write_locked "$_test_file" '{"key":"value"}' 2>/dev/null
_read_val="$(registry_read_json "test.json" '.key' | tr -d '"')"
run_test "registry_write_locked + registry_read_json roundtrip" "value" "$_read_val"

# ---------------------------------------------------------------------------
# Test 10: Metric append — file exists at metrics/test-proj/YYYY-MM-DD.jsonl
# ---------------------------------------------------------------------------
_today="$(date -u +"%Y-%m-%d" 2>/dev/null || python3 -c "from datetime import datetime,timezone; print(datetime.now(timezone.utc).strftime('%Y-%m-%d'))")"
_metric_path="test-proj/$_today.jsonl"
registry_append_metric "$_metric_path" '{"tokens":1000}'
if [ -f "$HARNESS_REGISTRY_DIR/metrics/$_metric_path" ]; then
    echo "PASS: registry_append_metric creates metrics/test-proj/$_today.jsonl"
    PASS=$((PASS + 1))
else
    echo "FAIL: metrics/test-proj/$_today.jsonl not found after registry_append_metric"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 11: Snapshot — registry_snapshot "test" creates dir in snapshots/
# ---------------------------------------------------------------------------
_snap_id="$(registry_snapshot "test" 2>/dev/null)"
if [ -d "$HARNESS_REGISTRY_DIR/snapshots/$_snap_id" ]; then
    echo "PASS: registry_snapshot creates snapshots/$_snap_id"
    PASS=$((PASS + 1))
else
    echo "FAIL: snapshot directory snapshots/$_snap_id not found"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 12: Schema check — registry_check_schema should succeed
# ---------------------------------------------------------------------------
if registry_check_schema 2>/dev/null; then
    echo "PASS: registry_check_schema succeeds"
    PASS=$((PASS + 1))
else
    echo "FAIL: registry_check_schema failed"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Test 13: Idempotent init — run registry_init again, registry_exists still true
# ---------------------------------------------------------------------------
registry_init 2>/dev/null >/dev/null
if registry_exists; then
    echo "PASS: registry_init is idempotent, registry_exists still true"
    PASS=$((PASS + 1))
else
    echo "FAIL: registry_exists returned false after second registry_init"
    FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------
# Results
# ---------------------------------------------------------------------------
echo ""
echo "Results: $PASS passed, $FAIL failed"

# Cleanup
rm -rf "$HARNESS_REGISTRY_DIR"

[ "$FAIL" -eq 0 ]
