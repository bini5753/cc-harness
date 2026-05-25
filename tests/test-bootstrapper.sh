#!/bin/sh
# Phase 3 bootstrapper smoke test
# Usage: sh tests/test-bootstrapper.sh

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

# -------------------------------------------------------
# Test 1: Bootstrapper files exist (>= 10 files)
# -------------------------------------------------------
echo "Test 1: Bootstrapper files exist"

BOOTSTRAPPER_DIR="$PROJECT_ROOT/bootstrapper"
REQUIRED_FILES="
  generate-claude-md.md
  generate-rules.md
  generate-hooks.md
  generate-commands.md
  generate-agents.md
  recommend-tools.md
  generate-permissions.md
  generate-guardrails.md
  generate-session-bridge.md
  generate-parallel.md
  generate-cost-profile.md
  generate-auto-mode.md
  generate-schedule.md
"

FOUND=0
for fname in $REQUIRED_FILES; do
  [ -z "$fname" ] && continue
  if [ -f "$BOOTSTRAPPER_DIR/$fname" ]; then
    FOUND=$((FOUND + 1))
  else
    echo "  MISSING: $fname"
  fi
done

if [ "$FOUND" -ge 10 ]; then
  pass "bootstrapper files exist ($FOUND found, need >= 10)"
else
  fail "insufficient bootstrapper files: $FOUND found, need >= 10"
fi

# -------------------------------------------------------
# Test 2: Template inheritance for all 6 project types
# -------------------------------------------------------
echo ""
echo "Test 2: Template inheritance for all 6 types"

RESOLVER="$PROJECT_ROOT/core/template-resolver.py"
BASE_JSON="$PROJECT_ROOT/profiles/base.json"
DEFAULTS_DIR="$PROJECT_ROOT/profiles/defaults"

ALL_TYPES_PASS=1
for type_id in data-pipeline-realtime automation-bot web-frontend api-backend ml-service content-agent; do
  type_json="$DEFAULTS_DIR/${type_id}.json"
  if [ ! -f "$type_json" ]; then
    fail "type profile missing: $type_id"
    ALL_TYPES_PASS=0
    continue
  fi

  OUT=$(python3 "$RESOLVER" resolve --base "$BASE_JSON" --type "$type_json" 2>/dev/null)
  if [ -z "$OUT" ]; then
    fail "template-resolver returned empty output for $type_id"
    ALL_TYPES_PASS=0
    continue
  fi

  # Check base field: context_budget
  CB=$(echo "$OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print('ok' if 'context_budget' in d else 'missing')" 2>/dev/null)
  if [ "$CB" != "ok" ]; then
    fail "$type_id: merged result missing context_budget (base field)"
    ALL_TYPES_PASS=0
    continue
  fi

  # Check type field: project_type
  PT=$(echo "$OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('project_type',''))" 2>/dev/null)
  if [ "$PT" != "$type_id" ]; then
    fail "$type_id: project_type='$PT' expected '$type_id'"
    ALL_TYPES_PASS=0
    continue
  fi

  echo "  PASS: $type_id (context_budget + project_type=$PT)"
  PASSED=$((PASSED + 1))
done

# -------------------------------------------------------
# Test 3: Profiler + template integration on a Python project
# -------------------------------------------------------
echo ""
echo "Test 3: Profiler + template integration (Python/FastAPI)"

PY_DIR=$(mktemp -d)
trap 'rm -rf "$PY_DIR"' EXIT

# Create project structure
mkdir -p "$PY_DIR/api"
cat > "$PY_DIR/app.py" <<'PYEOF'
from fastapi import FastAPI
app = FastAPI()

@app.get("/")
def root():
    return {"status": "ok"}
PYEOF

cat > "$PY_DIR/requirements.txt" <<'REQEOF'
fastapi==0.104.0
uvicorn[standard]==0.24.0
pydantic==2.4.0
httpx==0.25.0
pytest==7.4.0
REQEOF

cat > "$PY_DIR/api/routes.py" <<'ROUTESEOF'
from fastapi import APIRouter
router = APIRouter()

@router.get("/items")
def list_items():
    return []
ROUTESEOF

# Create ~25 files for "medium" complexity (need >= 20 for medium, < 100)
for i in $(seq 1 22); do
  printf '# module %d\ndef func_%d(): pass\n' "$i" "$i" > "$PY_DIR/api/module_${i}.py"
done

# Run profiler
PROFILER="$PROJECT_ROOT/core/profiler.sh"
PROFILE_OUT=$(sh "$PROFILER" "FastAPI 백엔드 서버" "$PY_DIR" 2>/dev/null)

if [ -z "$PROFILE_OUT" ]; then
  fail "profiler returned empty output"
else
  # Valid JSON check
  VALID=$(echo "$PROFILE_OUT" | python3 -c "import sys,json; json.load(sys.stdin); print('ok')" 2>/dev/null)
  if [ "$VALID" != "ok" ]; then
    fail "profiler output is not valid JSON"
  else
    pass "profiler output is valid JSON"

    # project_type check (FastAPI keyword -> api-backend)
    PTYPE=$(echo "$PROFILE_OUT" | python3 -c "import sys,json; print(json.load(sys.stdin).get('project_type',''))" 2>/dev/null)
    if [ "$PTYPE" = "api-backend" ]; then
      pass "project_type=api-backend (correct for FastAPI)"
    else
      fail "project_type='$PTYPE' expected 'api-backend'"
    fi

    # context_budget from base template merge
    CB=$(echo "$PROFILE_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print('ok' if 'context_budget' in d else 'missing')" 2>/dev/null)
    if [ "$CB" = "ok" ]; then
      pass "merged template has context_budget"
    else
      fail "merged profile missing context_budget"
    fi

    # permission_profile from base template merge
    PP=$(echo "$PROFILE_OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print('ok' if 'permission_profile' in d else 'missing')" 2>/dev/null)
    if [ "$PP" = "ok" ]; then
      pass "merged template has permission_profile"
    else
      fail "merged profile missing permission_profile"
    fi
  fi
fi

# -------------------------------------------------------
# Test 4: harness-init.md completeness check
# -------------------------------------------------------
echo ""
echo "Test 4: harness-init.md completeness check"

INIT_MD="$PROJECT_ROOT/commands/harness-init.md"

if [ ! -f "$INIT_MD" ]; then
  fail "harness-init.md not found"
else
  # Not a stub
  if grep -q "현재는 스텁입니다" "$INIT_MD" 2>/dev/null; then
    fail "harness-init.md is still a stub"
  else
    pass "harness-init.md is not a stub"
  fi

  # Contains "프로파일링"
  if grep -q "프로파일링" "$INIT_MD" 2>/dev/null; then
    pass "contains key section: 프로파일링"
  else
    fail "missing key section: 프로파일링"
  fi

  # Contains "--dry-run"
  if grep -q "\-\-dry-run" "$INIT_MD" 2>/dev/null; then
    pass "contains key section: --dry-run"
  else
    fail "missing key section: --dry-run"
  fi

  # Contains "승인"
  if grep -q "승인" "$INIT_MD" 2>/dev/null; then
    pass "contains key section: 승인"
  else
    fail "missing key section: 승인"
  fi

  # Contains "ai-project-system"
  if grep -q "ai-project-system" "$INIT_MD" 2>/dev/null; then
    pass "contains key section: ai-project-system"
  else
    fail "missing key section: ai-project-system"
  fi

  # At least 100 lines
  LINE_COUNT=$(wc -l < "$INIT_MD" | tr -d ' ')
  if [ "$LINE_COUNT" -ge 100 ]; then
    pass "harness-init.md has $LINE_COUNT lines (>= 100)"
  else
    fail "harness-init.md has only $LINE_COUNT lines (need >= 100)"
  fi
fi

# -------------------------------------------------------
# Summary
# -------------------------------------------------------
echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ] || exit 1
