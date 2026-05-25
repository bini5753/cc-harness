#!/bin/sh
# Phase 1 전체 스모크 테스트
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "═══════════════════════════════════════"
echo "  cc-harness 스모크 테스트 (Phase 1~11)"
echo "═══════════════════════════════════════"
echo ""

TOTAL_SUITES=0
FAILED_SUITES=0

for test_file in "$SCRIPT_DIR"/test-*.sh; do
    TOTAL_SUITES=$((TOTAL_SUITES+1))
    suite_name=$(basename "$test_file" .sh)
    echo "── $suite_name ──"

    if sh "$test_file" 2>/dev/null; then
        echo "  → SUITE PASSED"
    else
        echo "  → SUITE FAILED"
        FAILED_SUITES=$((FAILED_SUITES+1))
    fi
    echo ""
done

echo "═══════════════════════════════════════"
if [ "$FAILED_SUITES" -eq 0 ]; then
    echo "  ALL $TOTAL_SUITES SUITES PASSED"
else
    echo "  $FAILED_SUITES/$TOTAL_SUITES SUITES FAILED"
fi
echo "═══════════════════════════════════════"

[ "$FAILED_SUITES" -eq 0 ] || exit 1
