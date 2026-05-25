#!/bin/sh
# tests/test-profiler.sh — Smoke tests for core/profiler.sh
# Usage: sh tests/test-profiler.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROFILER="$PROJECT_ROOT/core/profiler.sh"

export PROFILER_BASE_DIR="$PROJECT_ROOT/core"

_passed=0
_failed=0
_cleanup_dirs=""

cleanup() {
    for _d in $_cleanup_dirs; do
        rm -rf "$_d"
    done
}
trap cleanup EXIT

assert_eq() {
    # $1 = test label, $2 = expected, $3 = actual
    if [ "$2" = "$3" ]; then
        echo "  PASS: $1 (expected=$2)"
        _passed=$((_passed + 1))
    else
        echo "  FAIL: $1 (expected=$2, got=$3)"
        _failed=$((_failed + 1))
    fi
}

# =========================================================================
# Test 1: Empty directory → hybrid / unknown / low
# =========================================================================
echo "--- Test 1: Empty directory ---"
EMPTY_DIR=$(mktemp -d)
_cleanup_dirs="$_cleanup_dirs $EMPTY_DIR"

result=$(sh "$PROFILER" "테스트 프로젝트" "$EMPTY_DIR")

t1_type=$(echo "$result" | jq -r '.project_type')
t1_lang=$(echo "$result" | jq -r '.stack.language')
t1_comp=$(echo "$result" | jq -r '.complexity')

assert_eq "project_type=hybrid" "hybrid" "$t1_type"
assert_eq "stack.language=unknown" "unknown" "$t1_lang"
assert_eq "complexity=low" "low" "$t1_comp"

# =========================================================================
# Test 2: Python API project → api-backend / python / medium
# =========================================================================
echo "--- Test 2: Python API project ---"
PY_DIR=$(mktemp -d)
_cleanup_dirs="$_cleanup_dirs $PY_DIR"

touch "$PY_DIR/app.py"
echo "fastapi" > "$PY_DIR/requirements.txt"
mkdir -p "$PY_DIR/api"
touch "$PY_DIR/api/__init__.py"
touch "$PY_DIR/api/routes.py"
touch "$PY_DIR/api/models.py"
touch "$PY_DIR/api/schemas.py"
touch "$PY_DIR/api/deps.py"
mkdir -p "$PY_DIR/tests"
touch "$PY_DIR/tests/__init__.py"
touch "$PY_DIR/tests/test_routes.py"
touch "$PY_DIR/tests/test_models.py"
touch "$PY_DIR/tests/conftest.py"
mkdir -p "$PY_DIR/core"
touch "$PY_DIR/core/__init__.py"
touch "$PY_DIR/core/config.py"
touch "$PY_DIR/core/database.py"
touch "$PY_DIR/core/security.py"
touch "$PY_DIR/main.py"
touch "$PY_DIR/Dockerfile"
touch "$PY_DIR/docker-compose.yml"
touch "$PY_DIR/.gitignore"
touch "$PY_DIR/README.md"
touch "$PY_DIR/alembic.ini"
mkdir -p "$PY_DIR/alembic/versions"
touch "$PY_DIR/alembic/env.py"
touch "$PY_DIR/alembic/versions/001_init.py"
# Total: ~25 files → medium complexity

result=$(sh "$PROFILER" "FastAPI 백엔드 서버" "$PY_DIR")

t2_type=$(echo "$result" | jq -r '.project_type')
t2_lang=$(echo "$result" | jq -r '.stack.language')
t2_comp=$(echo "$result" | jq -r '.complexity')
t2_fw=$(echo "$result" | jq -r '.stack.framework')

assert_eq "project_type=api-backend" "api-backend" "$t2_type"
assert_eq "stack.language=python" "python" "$t2_lang"
assert_eq "complexity=medium" "medium" "$t2_comp"
assert_eq "stack.framework=fastapi" "fastapi" "$t2_fw"

# =========================================================================
# Test 3: Node/React project → web-frontend / typescript
# =========================================================================
echo "--- Test 3: Node/React TypeScript project ---"
NODE_DIR=$(mktemp -d)
_cleanup_dirs="$_cleanup_dirs $NODE_DIR"

echo '{"name":"my-app","dependencies":{"react":"^18"}}' > "$NODE_DIR/package.json"
echo '{}' > "$NODE_DIR/tsconfig.json"
mkdir -p "$NODE_DIR/src/components"
touch "$NODE_DIR/src/App.tsx"
touch "$NODE_DIR/src/index.tsx"
touch "$NODE_DIR/src/components/Header.tsx"
touch "$NODE_DIR/src/components/Footer.tsx"
mkdir -p "$NODE_DIR/public"
touch "$NODE_DIR/public/index.html"

result=$(sh "$PROFILER" "React 프론트엔드 앱" "$NODE_DIR")

t3_type=$(echo "$result" | jq -r '.project_type')
t3_lang=$(echo "$result" | jq -r '.stack.language')
t3_inherited=$(echo "$result" | jq -r '.inherited_from')

assert_eq "project_type=web-frontend" "web-frontend" "$t3_type"
assert_eq "stack.language=typescript" "typescript" "$t3_lang"
assert_eq "inherited_from contains @base" "true" "$(echo "$t3_inherited" | grep -q '@base' && echo true || echo false)"

# =========================================================================
# Results
# =========================================================================
echo ""
echo "====================================="
echo "Results: $_passed passed, $_failed failed"
echo "====================================="

if [ "$_failed" -gt 0 ]; then
    exit 1
fi
exit 0
