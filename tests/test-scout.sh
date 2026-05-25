#!/bin/sh
# test-scout.sh — Phase 5 smoke tests for scout/ (scan, pattern-detector, eval-runner)
# Usage: sh tests/test-scout.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PASSED=0
FAILED=0

pass() {
    echo "  PASS: $1"
    PASSED=$((PASSED + 1))
}

fail() {
    echo "  FAIL: $1"
    FAILED=$((FAILED + 1))
}

# Use temp dirs
export HARNESS_REGISTRY_DIR=$(mktemp -d)
TEST_PROJ=$(mktemp -d)
trap 'rm -rf "$HARNESS_REGISTRY_DIR" "$TEST_PROJ" "$EMPTY_PROJ" "$NODE_PROJ" "$PY_PROJ"' EXIT

# Source registry for init
. "$PROJECT_ROOT/core/registry.sh"

# Initialize registry
registry_init >/dev/null 2>&1

# -------------------------------------------------------
# Test 1: sources.json is valid JSON with required structure
# -------------------------------------------------------
echo "Test 1: sources.json validity"

SOURCES_FILE="$PROJECT_ROOT/scout/sources.json"

if [ ! -f "$SOURCES_FILE" ]; then
    fail "sources.json not found"
else
    pass "sources.json exists"
fi

if jq empty "$SOURCES_FILE" 2>/dev/null; then
    pass "sources.json is valid JSON"
else
    fail "sources.json is not valid JSON"
fi

SOURCE_COUNT=$(jq '.sources | length' "$SOURCES_FILE" 2>/dev/null || echo "0")
if [ "$SOURCE_COUNT" -ge 8 ]; then
    pass "sources.json has $SOURCE_COUNT sources (>= 8)"
else
    fail "sources.json has only $SOURCE_COUNT sources"
fi

# Check required sources
for SRC_ID in npm_registry pip_registry mcp_servers cli_tools claude_powerup code_review; do
    HAS=$(jq -r ".sources[] | select(.id == \"$SRC_ID\") | .id" "$SOURCES_FILE" 2>/dev/null)
    if [ "$HAS" = "$SRC_ID" ]; then
        pass "sources.json contains: $SRC_ID"
    else
        fail "sources.json missing: $SRC_ID"
    fi
done

# Check scan_config exists
HAS_CONFIG=$(jq 'has("scan_config")' "$SOURCES_FILE" 2>/dev/null || echo "false")
if [ "$HAS_CONFIG" = "true" ]; then
    pass "sources.json has scan_config"
else
    fail "sources.json missing scan_config"
fi

# -------------------------------------------------------
# Test 2: scan.sh on empty project — runs without crash, 0 findings
# -------------------------------------------------------
echo ""
echo "Test 2: scan.sh on empty project"

EMPTY_PROJ=$(mktemp -d)

SCAN_EXIT=0
SCAN_OUT=$(sh "$PROJECT_ROOT/scout/scan.sh" "$EMPTY_PROJ" 2>/dev/null) || SCAN_EXIT=$?

if [ "$SCAN_EXIT" -eq 0 ]; then
    pass "scan.sh runs on empty project (exit 0)"
else
    fail "scan.sh failed on empty project (exit $SCAN_EXIT)"
fi

if [ -n "$SCAN_OUT" ]; then
    pass "scan.sh produces output on empty project"
else
    fail "scan.sh produced no output"
fi

# -------------------------------------------------------
# Test 3: scan.sh --json produces valid JSON
# -------------------------------------------------------
echo ""
echo "Test 3: scan.sh --json output"

SCAN_JSON=$(sh "$PROJECT_ROOT/scout/scan.sh" "$EMPTY_PROJ" --json 2>/dev/null) || true

VALID=$(echo "$SCAN_JSON" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null || echo "invalid")
if [ "$VALID" = "ok" ]; then
    pass "scan.sh --json output is valid JSON"
else
    fail "scan.sh --json output is not valid JSON"
fi

HAS_FIELDS=$(echo "$SCAN_JSON" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ok = all(k in d for k in ['project_dir','language','sources_scanned','finding_count','findings'])
print('ok' if ok else 'missing')
" 2>/dev/null || echo "error")

if [ "$HAS_FIELDS" = "ok" ]; then
    pass "scan.sh JSON has required fields"
else
    fail "scan.sh JSON missing required fields"
fi

# -------------------------------------------------------
# Test 4: scan.sh on Node project — detects language
# -------------------------------------------------------
echo ""
echo "Test 4: scan.sh on Node project"

NODE_PROJ=$(mktemp -d)
cat > "$NODE_PROJ/package.json" <<'PKGEOF'
{
  "name": "test-node-project",
  "version": "1.0.0",
  "dependencies": {"express": "^4.18.0"}
}
PKGEOF

NODE_SCAN=$(sh "$PROJECT_ROOT/scout/scan.sh" "$NODE_PROJ" --json 2>/dev/null) || true

NODE_LANG=$(echo "$NODE_SCAN" | python3 -c "import sys,json; print(json.load(sys.stdin).get('language',''))" 2>/dev/null || echo "")
if [ "$NODE_LANG" = "javascript" ]; then
    pass "Node project detected as javascript"
else
    fail "Node project language detection: got '$NODE_LANG' expected 'javascript'"
fi

# -------------------------------------------------------
# Test 5: scan.sh on Python project — detects language
# -------------------------------------------------------
echo ""
echo "Test 5: scan.sh on Python project"

PY_PROJ=$(mktemp -d)
echo "flask>=2.0" > "$PY_PROJ/requirements.txt"
touch "$PY_PROJ/app.py"

PY_SCAN=$(sh "$PROJECT_ROOT/scout/scan.sh" "$PY_PROJ" --json 2>/dev/null) || true

PY_LANG=$(echo "$PY_SCAN" | python3 -c "import sys,json; print(json.load(sys.stdin).get('language',''))" 2>/dev/null || echo "")
if [ "$PY_LANG" = "python" ]; then
    pass "Python project detected as python"
else
    fail "Python project language detection: got '$PY_LANG' expected 'python'"
fi

# -------------------------------------------------------
# Test 6: pattern-detector.py on empty project
# -------------------------------------------------------
echo ""
echo "Test 6: pattern-detector.py on empty project"

PD_EXIT=0
PD_OUT=$(python3 "$PROJECT_ROOT/scout/pattern-detector.py" "$EMPTY_PROJ" --json 2>/dev/null) || PD_EXIT=$?

if [ "$PD_EXIT" -eq 0 ]; then
    pass "pattern-detector.py runs on empty project (exit 0)"
else
    fail "pattern-detector.py failed on empty project (exit $PD_EXIT)"
fi

PD_VALID=$(echo "$PD_OUT" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null || echo "invalid")
if [ "$PD_VALID" = "ok" ]; then
    pass "pattern-detector.py --json output is valid JSON"
else
    fail "pattern-detector.py --json output is not valid JSON"
fi

PD_HAS=$(echo "$PD_OUT" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ok = all(k in d for k in ['project_dir','language','pattern_count','patterns'])
print('ok' if ok else 'missing')
" 2>/dev/null || echo "error")

if [ "$PD_HAS" = "ok" ]; then
    pass "pattern-detector.py JSON has required fields"
else
    fail "pattern-detector.py JSON missing required fields"
fi

# -------------------------------------------------------
# Test 7: pattern-detector.py detects no-testing pattern
# -------------------------------------------------------
echo ""
echo "Test 7: pattern-detector.py detects patterns"

# Create a Node project with no tests
NOTEST_PROJ=$(mktemp -d)
cat > "$NOTEST_PROJ/package.json" <<'PKGEOF'
{
  "name": "no-test-project",
  "version": "1.0.0",
  "scripts": {}
}
PKGEOF
echo "console.log('hello');" > "$NOTEST_PROJ/index.js"

PD_NOTEST=$(python3 "$PROJECT_ROOT/scout/pattern-detector.py" "$NOTEST_PROJ" --json 2>/dev/null) || true

HAS_NOTEST=$(echo "$PD_NOTEST" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ids = [p['id'] for p in d.get('patterns',[])]
print('found' if 'no_testing' in ids else 'missing')
" 2>/dev/null || echo "error")

if [ "$HAS_NOTEST" = "found" ]; then
    pass "pattern-detector detects no_testing pattern"
else
    fail "pattern-detector did not detect no_testing pattern"
fi

# Check no_ci pattern (no .github/workflows)
HAS_NOCI=$(echo "$PD_NOTEST" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ids = [p['id'] for p in d.get('patterns',[])]
print('found' if 'no_ci' in ids else 'missing')
" 2>/dev/null || echo "error")

if [ "$HAS_NOCI" = "found" ]; then
    pass "pattern-detector detects no_ci pattern"
else
    fail "pattern-detector did not detect no_ci pattern"
fi

rm -rf "$NOTEST_PROJ"

# -------------------------------------------------------
# Test 8: pattern-detector.py detects env_secrets pattern
# -------------------------------------------------------
echo ""
echo "Test 8: pattern-detector.py detects env_secrets"

ENV_PROJ=$(mktemp -d)
echo "SECRET_KEY=abc123" > "$ENV_PROJ/.env"

PD_ENV=$(python3 "$PROJECT_ROOT/scout/pattern-detector.py" "$ENV_PROJ" --json 2>/dev/null) || true

HAS_ENV=$(echo "$PD_ENV" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ids = [p['id'] for p in d.get('patterns',[])]
print('found' if 'env_secrets' in ids else 'missing')
" 2>/dev/null || echo "error")

if [ "$HAS_ENV" = "found" ]; then
    pass "pattern-detector detects env_secrets pattern"
else
    fail "pattern-detector did not detect env_secrets pattern"
fi

rm -rf "$ENV_PROJ"

# -------------------------------------------------------
# Test 9: eval-runner.sh on empty project — runs without crash
# -------------------------------------------------------
echo ""
echo "Test 9: eval-runner.sh on empty project"

ER_EXIT=0
ER_OUT=$(sh "$PROJECT_ROOT/scout/eval-runner.sh" "$EMPTY_PROJ" --json 2>/dev/null) || ER_EXIT=$?

if [ "$ER_EXIT" -eq 0 ]; then
    pass "eval-runner.sh runs on empty project (exit 0)"
else
    fail "eval-runner.sh failed on empty project (exit $ER_EXIT)"
fi

ER_VALID=$(echo "$ER_OUT" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null || echo "invalid")
if [ "$ER_VALID" = "ok" ]; then
    pass "eval-runner.sh --json output is valid JSON"
else
    fail "eval-runner.sh --json output is not valid JSON"
fi

ER_HAS=$(echo "$ER_OUT" | python3 -c "
import sys,json
d = json.load(sys.stdin)
ok = all(k in d for k in ['total_evaluations','evaluations'])
print('ok' if ok else 'missing')
" 2>/dev/null || echo "error")

if [ "$ER_HAS" = "ok" ]; then
    pass "eval-runner.sh JSON has required fields"
else
    fail "eval-runner.sh JSON missing required fields"
fi

# -------------------------------------------------------
# Test 10: eval-runner.sh on Node project — produces evaluations
# -------------------------------------------------------
echo ""
echo "Test 10: eval-runner.sh on Node project with patterns"

# Reuse NODE_PROJ (has express dep but no tests/linter/CI)
ER_NODE=$(sh "$PROJECT_ROOT/scout/eval-runner.sh" "$NODE_PROJ" --json 2>/dev/null) || true

ER_NODE_COUNT=$(echo "$ER_NODE" | python3 -c "import sys,json; print(json.load(sys.stdin).get('total_evaluations',0))" 2>/dev/null || echo "0")
if [ "$ER_NODE_COUNT" -gt 0 ]; then
    pass "eval-runner.sh produces $ER_NODE_COUNT evaluations for Node project"
else
    fail "eval-runner.sh produced 0 evaluations for Node project"
fi

# Check grade distribution exists
ER_NODE_GRADES=$(echo "$ER_NODE" | python3 -c "
import sys,json
d = json.load(sys.stdin)
grades = set(e.get('grade','') for e in d.get('evaluations',[]))
print(','.join(sorted(grades)))
" 2>/dev/null || echo "")

if [ -n "$ER_NODE_GRADES" ]; then
    pass "eval-runner.sh assigns grades: $ER_NODE_GRADES"
else
    fail "eval-runner.sh did not assign grades"
fi

# -------------------------------------------------------
# Test 11: eval-runner.sh weighted scores are valid
# -------------------------------------------------------
echo ""
echo "Test 11: eval-runner.sh weighted scores"

SCORES_VALID=$(echo "$ER_NODE" | python3 -c "
import sys,json
d = json.load(sys.stdin)
for e in d.get('evaluations',[]):
    s = e.get('weighted_score',0)
    if not (0 <= s <= 10):
        print('invalid')
        sys.exit()
print('ok')
" 2>/dev/null || echo "error")

if [ "$SCORES_VALID" = "ok" ]; then
    pass "all weighted scores in valid range [0, 10]"
else
    fail "some weighted scores out of range"
fi

# -------------------------------------------------------
# Test 12: scan.sh records scan history
# -------------------------------------------------------
echo ""
echo "Test 12: scan.sh records scan history"

sh "$PROJECT_ROOT/scout/scan.sh" "$NODE_PROJ" --json >/dev/null 2>&1 || true

HIST_FILE="$HARNESS_REGISTRY_DIR/scout-history/scan-log.jsonl"
if [ -f "$HIST_FILE" ]; then
    pass "scan history file exists"
    HIST_LINE=$(tail -1 "$HIST_FILE" 2>/dev/null)
    HIST_VALID=$(echo "$HIST_LINE" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null || echo "invalid")
    if [ "$HIST_VALID" = "ok" ]; then
        pass "scan history entry is valid JSON"
    else
        fail "scan history entry is not valid JSON"
    fi
else
    fail "scan history file not found"
fi

# -------------------------------------------------------
# Test 13: harness-scout.md is fully implemented
# -------------------------------------------------------
echo ""
echo "Test 13: harness-scout.md completeness"

SCOUT_MD="$PROJECT_ROOT/commands/harness-scout.md"

if grep -q "현재는 스텁\|현재 스텁\|Phase 5에서 구현" "$SCOUT_MD" 2>/dev/null; then
    fail "harness-scout.md is still a stub"
else
    pass "harness-scout.md is not a stub"
fi

for KEYWORD in "소스 스캔" "패턴 분석" "평가" "보고서" "skill-creator" "에러 처리"; do
    if grep -q "$KEYWORD" "$SCOUT_MD" 2>/dev/null; then
        pass "harness-scout.md contains: $KEYWORD"
    else
        fail "harness-scout.md missing: $KEYWORD"
    fi
done

SCOUT_LINES=$(wc -l < "$SCOUT_MD" | tr -d ' ')
if [ "$SCOUT_LINES" -ge 100 ]; then
    pass "harness-scout.md has $SCOUT_LINES lines (>= 100)"
else
    fail "harness-scout.md has only $SCOUT_LINES lines (need >= 100)"
fi

# -------------------------------------------------------
# Test 14: evaluate.md exists and has evaluation criteria
# -------------------------------------------------------
echo ""
echo "Test 14: evaluate.md completeness"

EVAL_MD="$PROJECT_ROOT/scout/evaluate.md"
if [ ! -f "$EVAL_MD" ]; then
    fail "evaluate.md not found"
else
    pass "evaluate.md exists"

    for KEYWORD in "호환성" "가치" "비용" "위험" "성숙도" "skill-creator"; do
        if grep -q "$KEYWORD" "$EVAL_MD" 2>/dev/null; then
            pass "evaluate.md contains: $KEYWORD"
        else
            fail "evaluate.md missing: $KEYWORD"
        fi
    done
fi

# -------------------------------------------------------
# Test 15: report-template.md exists
# -------------------------------------------------------
echo ""
echo "Test 15: report-template.md completeness"

REPORT_MD="$PROJECT_ROOT/scout/report-template.md"
if [ ! -f "$REPORT_MD" ]; then
    fail "report-template.md not found"
else
    pass "report-template.md exists"

    for KEYWORD in "강력 추천" "추천" "참고" "다음 단계"; do
        if grep -q "$KEYWORD" "$REPORT_MD" 2>/dev/null; then
            pass "report-template.md contains: $KEYWORD"
        else
            fail "report-template.md missing: $KEYWORD"
        fi
    done
fi

# -------------------------------------------------------
# Test 16: scout/ files all have valid syntax
# -------------------------------------------------------
echo ""
echo "Test 16: scout/ syntax validation"

for _f in "$PROJECT_ROOT/scout"/*.sh; do
    [ -f "$_f" ] || continue
    if bash -n "$_f" 2>/dev/null; then
        pass "$(basename "$_f") bash syntax OK"
    else
        fail "$(basename "$_f") bash syntax error"
    fi
done

for _f in "$PROJECT_ROOT/scout"/*.py; do
    [ -f "$_f" ] || continue
    if python3 -c "import py_compile; py_compile.compile('$_f', doraise=True)" 2>/dev/null; then
        pass "$(basename "$_f") python syntax OK"
    else
        fail "$(basename "$_f") python syntax error"
    fi
done

# -------------------------------------------------------
# Summary
# -------------------------------------------------------
echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ] || exit 1
