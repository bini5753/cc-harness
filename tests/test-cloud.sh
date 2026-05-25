#!/bin/sh
# test-cloud.sh — Phase 10.5 smoke tests for cloud/
# Usage: sh tests/test-cloud.sh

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

# jq helpers that use printf to safely handle \n in JSON strings
jq_valid() { printf '%s\n' "$1" | jq empty 2>/dev/null; }
jq_check() { printf '%s\n' "$1" | jq -e "$2" >/dev/null 2>&1; }
jq_raw()   { printf '%s\n' "$1" | jq -r "$2" 2>/dev/null; }
jq_val()   { printf '%s\n' "$1" | jq "$2" 2>/dev/null; }

# Use temp registry and temp project dir
export HARNESS_REGISTRY_DIR=$(mktemp -d)
. "$PROJECT_ROOT/core/registry.sh"
registry_init >/dev/null 2>&1
TEMP_PROJECT=$(mktemp -d)
mkdir -p "$TEMP_PROJECT/.claude"
trap 'rm -rf "$TEMP_PROJECT" "$HARNESS_REGISTRY_DIR"' EXIT

# -------------------------------------------------------
# Test 1: cloud-tasks-generator.py syntax
# -------------------------------------------------------
echo "Test 1: cloud-tasks-generator.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" 2>/dev/null; then
    pass "cloud-tasks-generator.py python syntax OK"
else
    fail "cloud-tasks-generator.py python syntax error"
fi

# -------------------------------------------------------
# Test 2: github-action-generator.py syntax
# -------------------------------------------------------
echo "Test 2: github-action-generator.py syntax"

if python3 -m py_compile "$PROJECT_ROOT/cloud/github-action-generator.py" 2>/dev/null; then
    pass "github-action-generator.py python syntax OK"
else
    fail "github-action-generator.py python syntax error"
fi

# -------------------------------------------------------
# Test 3: cloud-tasks-generator.py --project-type api-backend --json
# -------------------------------------------------------
echo "Test 3: cloud-tasks-generator.py api-backend JSON output"

CTG_OUT="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type api-backend --json 2>/dev/null)"

if jq_valid "$CTG_OUT"; then
    pass "api-backend: valid JSON"
else
    fail "api-backend: output is not valid JSON"
fi

if jq_check "$CTG_OUT" '.presets | type == "array"'; then
    pass "api-backend: has presets array"
else
    fail "api-backend: missing presets array"
fi

if jq_check "$CTG_OUT" '.presets | length >= 1'; then
    pass "api-backend: presets array is non-empty"
else
    fail "api-backend: presets array is empty"
fi

if jq_check "$CTG_OUT" '.project_type == "api-backend"'; then
    pass "api-backend: project_type field correct"
else
    fail "api-backend: project_type field mismatch"
fi

# -------------------------------------------------------
# Test 4: Presets have required fields
# -------------------------------------------------------
echo "Test 4: Presets have required fields"

for _field in name schedule_cron prompt estimated_tokens; do
    if jq_check "$CTG_OUT" ".presets[0].${_field}"; then
        pass "preset[0] has field: $_field"
    else
        fail "preset[0] missing field: $_field"
    fi
done

if jq_check "$CTG_OUT" '.presets[0].estimated_tokens | type == "number"'; then
    pass "estimated_tokens is a number"
else
    fail "estimated_tokens is not a number"
fi

# -------------------------------------------------------
# Test 5: --project-type web-frontend produces different presets
# -------------------------------------------------------
echo "Test 5: cloud-tasks-generator.py web-frontend"

WF_OUT="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type web-frontend --json 2>/dev/null)"

if jq_valid "$WF_OUT"; then
    pass "web-frontend: valid JSON"
else
    fail "web-frontend: output is not valid JSON"
fi

if jq_check "$WF_OUT" '.project_type == "web-frontend"'; then
    pass "web-frontend: project_type correct"
else
    fail "web-frontend: project_type mismatch"
fi

CTG_NAME="$(jq_raw "$CTG_OUT" '.presets[0].name')"
WF_NAME="$(jq_raw "$WF_OUT" '.presets[0].name')"
if [ "$CTG_NAME" != "$WF_NAME" ]; then
    pass "web-frontend: different presets from api-backend"
else
    fail "web-frontend: same preset name as api-backend (expected different)"
fi

# -------------------------------------------------------
# Test 6: setup_guide field present with steps
# -------------------------------------------------------
echo "Test 6: setup_guide field with steps"

if jq_check "$CTG_OUT" '.setup_guide | type == "object"'; then
    pass "setup_guide is an object"
else
    fail "setup_guide missing or wrong type"
fi

if jq_check "$CTG_OUT" '.setup_guide.steps | type == "array"'; then
    pass "setup_guide has steps array"
else
    fail "setup_guide missing steps array"
fi

STEP_COUNT="$(jq_val "$CTG_OUT" '.setup_guide.steps | length')"
if [ "$STEP_COUNT" -ge 3 ] 2>/dev/null; then
    pass "setup_guide has ${STEP_COUNT} steps (>= 3)"
else
    fail "setup_guide has ${STEP_COUNT} steps (expected >= 3)"
fi

# -------------------------------------------------------
# Test 7: cloud-tasks-prompt-builder.md
# -------------------------------------------------------
echo "Test 7: cloud-tasks-prompt-builder.md"

CTPB_FILE="$PROJECT_ROOT/cloud/cloud-tasks-prompt-builder.md"

if [ -f "$CTPB_FILE" ]; then
    pass "cloud-tasks-prompt-builder.md exists"
else
    fail "cloud-tasks-prompt-builder.md not found"
fi

if head -1 "$CTPB_FILE" | grep -q "^---"; then
    pass "cloud-tasks-prompt-builder.md has frontmatter"
else
    fail "cloud-tasks-prompt-builder.md missing frontmatter"
fi

for _kw in "자기완결" "프롬프트" "claude/" "환경변수"; do
    if grep -q "$_kw" "$CTPB_FILE" 2>/dev/null; then
        pass "cloud-tasks-prompt-builder.md contains: $_kw"
    else
        fail "cloud-tasks-prompt-builder.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 8: auto-fix-advisor.md
# -------------------------------------------------------
echo "Test 8: auto-fix-advisor.md"

AFA_FILE="$PROJECT_ROOT/cloud/auto-fix-advisor.md"

if [ -f "$AFA_FILE" ]; then
    pass "auto-fix-advisor.md exists"
else
    fail "auto-fix-advisor.md not found"
fi

if head -1 "$AFA_FILE" | grep -q "^---"; then
    pass "auto-fix-advisor.md has frontmatter"
else
    fail "auto-fix-advisor.md missing frontmatter"
fi

for _kw in "Auto-Fix" "CI" "안전장치" "자동 머지"; do
    if grep -q "$_kw" "$AFA_FILE" 2>/dev/null; then
        pass "auto-fix-advisor.md contains: $_kw"
    else
        fail "auto-fix-advisor.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 9: github-action-generator.py --json output
# -------------------------------------------------------
echo "Test 9: github-action-generator.py api-backend JSON output"

GA_TMPDIR=$(mktemp -d)
GA_OUT="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --json \
    --output "$GA_TMPDIR/claude-auto-fix-api-backend.yml" \
    2>/dev/null)"

if jq_valid "$GA_OUT"; then
    pass "github-action-generator: valid JSON"
else
    fail "github-action-generator: output is not valid JSON"
fi

if jq_check "$GA_OUT" '.yaml | type == "string"'; then
    pass "github-action-generator: has yaml field"
else
    fail "github-action-generator: missing yaml field"
fi

if jq_check "$GA_OUT" '.project_type == "api-backend"'; then
    pass "github-action-generator: project_type correct"
else
    fail "github-action-generator: project_type mismatch"
fi

# -------------------------------------------------------
# Test 10: yaml contains required strings
# -------------------------------------------------------
echo "Test 10: yaml contains required keywords"

YAML_CONTENT="$(jq_raw "$GA_OUT" '.yaml')"

for _kw in "claude-code-action" "anthropic_api_key"; do
    if printf '%s\n' "$YAML_CONTENT" | grep -q "$_kw"; then
        pass "yaml contains: $_kw"
    else
        fail "yaml missing: $_kw"
    fi
done

for _kw in "name:" "on:" "jobs:"; do
    if printf '%s\n' "$YAML_CONTENT" | grep -q "$_kw"; then
        pass "yaml contains structural keyword: $_kw"
    else
        fail "yaml missing structural keyword: $_kw"
    fi
done

# -------------------------------------------------------
# Test 11: --trigger pull_request produces different trigger
# -------------------------------------------------------
echo "Test 11: --trigger pull_request"

GA_PR_TMPDIR=$(mktemp -d)
GA_PR_OUT="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --trigger pull_request \
    --json \
    --output "$GA_PR_TMPDIR/claude-auto-fix.yml" \
    2>/dev/null)"

if jq_valid "$GA_PR_OUT"; then
    pass "--trigger pull_request: valid JSON"
else
    fail "--trigger pull_request: output is not valid JSON"
fi

if jq_check "$GA_PR_OUT" '.trigger == "pull_request"'; then
    pass "--trigger pull_request: trigger field is pull_request"
else
    fail "--trigger pull_request: trigger field mismatch"
fi

YAML_PR="$(jq_raw "$GA_PR_OUT" '.yaml')"
if printf '%s\n' "$YAML_PR" | grep -q "pull_request"; then
    pass "--trigger pull_request: yaml contains pull_request trigger"
else
    fail "--trigger pull_request: yaml missing pull_request trigger"
fi

YAML_CS="$(jq_raw "$GA_OUT" '.yaml')"
if [ "$YAML_PR" != "$YAML_CS" ]; then
    pass "--trigger pull_request: yaml differs from default check_suite"
else
    fail "--trigger pull_request: yaml identical to check_suite (expected different)"
fi

rm -rf "$GA_TMPDIR" "$GA_PR_TMPDIR"

# -------------------------------------------------------
# Test 12: --output flag writes YAML file
# -------------------------------------------------------
echo "Test 12: --output flag writes YAML file"

OUTPUT_TMPDIR=$(mktemp -d)
OUTPUT_FILE="$OUTPUT_TMPDIR/test-workflow.yml"

python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --output "$OUTPUT_FILE" \
    >/dev/null 2>/dev/null

if [ -f "$OUTPUT_FILE" ]; then
    pass "--output: YAML file created at specified path"
else
    fail "--output: YAML file not found at specified path"
fi

OUTPUT_LINES="$(wc -l < "$OUTPUT_FILE" | tr -d ' ')"
if [ "$OUTPUT_LINES" -ge 10 ] 2>/dev/null; then
    pass "--output: YAML file has ${OUTPUT_LINES} lines (>= 10)"
else
    fail "--output: YAML file has ${OUTPUT_LINES} lines (expected >= 10)"
fi

if grep -q "claude-code-action" "$OUTPUT_FILE" 2>/dev/null; then
    pass "--output: written file contains claude-code-action"
else
    fail "--output: written file missing claude-code-action"
fi

rm -rf "$OUTPUT_TMPDIR"

# -------------------------------------------------------
# Test 13: code-review-advisor.md
# -------------------------------------------------------
echo "Test 13: code-review-advisor.md"

CRA_FILE="$PROJECT_ROOT/cloud/code-review-advisor.md"

if [ -f "$CRA_FILE" ]; then
    pass "code-review-advisor.md exists"
else
    fail "code-review-advisor.md not found"
fi

if head -1 "$CRA_FILE" | grep -q "^---"; then
    pass "code-review-advisor.md has frontmatter"
else
    fail "code-review-advisor.md missing frontmatter"
fi

for _kw in "Code Review" "Team" "Enterprise" "비용"; do
    if grep -q "$_kw" "$CRA_FILE" 2>/dev/null; then
        pass "code-review-advisor.md contains: $_kw"
    else
        fail "code-review-advisor.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 14: harness-auto-fix.md completeness
# -------------------------------------------------------
echo "Test 14: harness-auto-fix.md no stub + keywords"

HAF_FILE="$PROJECT_ROOT/commands/harness-auto-fix.md"

if [ -f "$HAF_FILE" ]; then
    pass "harness-auto-fix.md exists"
else
    fail "harness-auto-fix.md not found"
fi

if grep -q "스텁" "$HAF_FILE" 2>/dev/null; then
    fail "harness-auto-fix.md contains stub marker"
else
    pass "harness-auto-fix.md no stub marker"
fi

for _kw in "Auto-Fix" "claude-code-action" "trigger" "안전장치" "에러 처리"; do
    if grep -q "$_kw" "$HAF_FILE" 2>/dev/null; then
        pass "harness-auto-fix.md contains: $_kw"
    else
        fail "harness-auto-fix.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 15: harness-auto-fix.md sections
# -------------------------------------------------------
echo "Test 15: harness-auto-fix.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HAF_FILE" 2>/dev/null; then
        pass "harness-auto-fix.md has section: $_section"
    else
        fail "harness-auto-fix.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 16: harness-cloud-schedule.md no stub + keywords
# -------------------------------------------------------
echo "Test 16: harness-cloud-schedule.md no stub + keywords"

HCS_FILE="$PROJECT_ROOT/commands/harness-cloud-schedule.md"

if [ -f "$HCS_FILE" ]; then
    pass "harness-cloud-schedule.md exists"
else
    fail "harness-cloud-schedule.md not found"
fi

if grep -q "스텁" "$HCS_FILE" 2>/dev/null; then
    fail "harness-cloud-schedule.md contains stub marker"
else
    pass "harness-cloud-schedule.md no stub marker"
fi

for _kw in "Cloud" "프리셋" "스케줄" "비용" "에러 처리"; do
    if grep -q "$_kw" "$HCS_FILE" 2>/dev/null; then
        pass "harness-cloud-schedule.md contains: $_kw"
    else
        fail "harness-cloud-schedule.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 17: harness-cloud-schedule.md sections
# -------------------------------------------------------
echo "Test 17: harness-cloud-schedule.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HCS_FILE" 2>/dev/null; then
        pass "harness-cloud-schedule.md has section: $_section"
    else
        fail "harness-cloud-schedule.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 18: harness-plan-check.md no stub + keywords
# -------------------------------------------------------
echo "Test 18: harness-plan-check.md no stub + keywords"

HPC_FILE="$PROJECT_ROOT/commands/harness-plan-check.md"

if [ -f "$HPC_FILE" ]; then
    pass "harness-plan-check.md exists"
else
    fail "harness-plan-check.md not found"
fi

if grep -q "스텁" "$HPC_FILE" 2>/dev/null; then
    fail "harness-plan-check.md contains stub marker"
else
    pass "harness-plan-check.md no stub marker"
fi

for _kw in "플랜" "기능" "Auto Mode" "Code Review" "에러 처리"; do
    if grep -q "$_kw" "$HPC_FILE" 2>/dev/null; then
        pass "harness-plan-check.md contains: $_kw"
    else
        fail "harness-plan-check.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 19: harness-plan-check.md sections
# -------------------------------------------------------
echo "Test 19: harness-plan-check.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HPC_FILE" 2>/dev/null; then
        pass "harness-plan-check.md has section: $_section"
    else
        fail "harness-plan-check.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 20: harness-ci-status.md no stub + keywords
# -------------------------------------------------------
echo "Test 20: harness-ci-status.md no stub + keywords"

HCI_FILE="$PROJECT_ROOT/commands/harness-ci-status.md"

if [ -f "$HCI_FILE" ]; then
    pass "harness-ci-status.md exists"
else
    fail "harness-ci-status.md not found"
fi

if grep -q "스텁" "$HCI_FILE" 2>/dev/null; then
    fail "harness-ci-status.md contains stub marker"
else
    pass "harness-ci-status.md no stub marker"
fi

for _kw in "CI" "GitHub Actions" "claude-code-action" "에러 처리"; do
    if grep -q "$_kw" "$HCI_FILE" 2>/dev/null; then
        pass "harness-ci-status.md contains: $_kw"
    else
        fail "harness-ci-status.md missing: $_kw"
    fi
done

# -------------------------------------------------------
# Test 21: harness-ci-status.md sections
# -------------------------------------------------------
echo "Test 21: harness-ci-status.md sections"

for _section in "실행 흐름" "옵션" "에러 처리" "연동 커맨드"; do
    if grep -q "$_section" "$HCI_FILE" 2>/dev/null; then
        pass "harness-ci-status.md has section: $_section"
    else
        fail "harness-ci-status.md missing section: $_section"
    fi
done

# -------------------------------------------------------
# Test 22: Preset cron expressions satisfy >=1hr interval
# -------------------------------------------------------
echo "Test 22: Preset cron expressions satisfy >=1hr interval"

for _ptype in api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent generic; do
    _pout="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type "$_ptype" --json 2>/dev/null)"
    _cron="$(jq_raw "$_pout" '.presets[0].schedule_cron')"
    _minute_field="$(echo "$_cron" | awk '{print $1}')"
    if [ "$_minute_field" != "*" ] && [ -n "$_minute_field" ]; then
        pass "cron for ${_ptype}: minute field '${_minute_field}' not bare '*' (satisfies >=1hr)"
    else
        fail "cron for ${_ptype}: minute field '${_minute_field}' is bare '*' (sub-hourly, violates constraint)"
    fi
done

# -------------------------------------------------------
# Test 23: github-action-generator.py YAML structural validity
# -------------------------------------------------------
echo "Test 23: github-action-generator.py YAML structural validity"

GA_VALID_TMPDIR=$(mktemp -d)
GA_VALID_OUT="$(python3 "$PROJECT_ROOT/cloud/github-action-generator.py" \
    --project-type api-backend \
    --json \
    --output "$GA_VALID_TMPDIR/workflow.yml" \
    2>/dev/null)"

YAML_VALID="$(jq_raw "$GA_VALID_OUT" '.yaml')"

for _kw in "name:" "on:" "jobs:"; do
    if printf '%s\n' "$YAML_VALID" | grep -q "^${_kw}"; then
        pass "YAML has top-level key: $_kw"
    else
        fail "YAML missing top-level key: $_kw"
    fi
done

if printf '%s\n' "$YAML_VALID" | grep -q "concurrency:"; then
    pass "YAML contains concurrency block"
else
    fail "YAML missing concurrency block"
fi

rm -rf "$GA_VALID_TMPDIR"

# -------------------------------------------------------
# Test 24: All 6 project types produce valid output from cloud-tasks-generator.py
# -------------------------------------------------------
echo "Test 24: All 6 project types produce valid cloud-tasks output"

ALL_TYPES="api-backend web-frontend data-pipeline-realtime automation-bot ml-service content-agent"
for _ptype in $ALL_TYPES; do
    _out="$(python3 "$PROJECT_ROOT/cloud/cloud-tasks-generator.py" --project-type "$_ptype" --json 2>/dev/null)"
    if jq_valid "$_out"; then
        pass "${_ptype}: valid JSON output"
    else
        fail "${_ptype}: invalid JSON output"
    fi

    if jq_check "$_out" '.presets | length >= 1'; then
        pass "${_ptype}: presets non-empty"
    else
        fail "${_ptype}: presets empty"
    fi

    if jq_check "$_out" '.setup_guide.steps | length >= 1'; then
        pass "${_ptype}: setup_guide has steps"
    else
        fail "${_ptype}: setup_guide missing steps"
    fi
done

# -------------------------------------------------------
# Results
# -------------------------------------------------------

echo ""
echo "Results: $PASSED passed, $FAILED failed"
if [ "$FAILED" -gt 0 ]; then
    echo "  → SUITE FAILED"
    exit 1
else
    echo "  → SUITE PASSED"
fi
