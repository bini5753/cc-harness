#!/usr/bin/env python3
"""
scout/pattern-detector.py — Detect project patterns and match tool recommendations.

Analyzes project code/configuration to identify patterns that could benefit from
specific tools, MCP servers, or workflow improvements.

Usage:
    python3 scout/pattern-detector.py <project_dir> [--json] [--verbose]

Exit codes:
    0 = analysis complete
    1 = error
    2 = usage error
"""

import json
import os
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# Pattern definitions
# ---------------------------------------------------------------------------

PATTERNS = [
    {
        "id": "no_testing",
        "name": "테스트 미설정",
        "description": "테스트 프레임워크가 설정되어 있지 않음",
        "severity": "medium",
        "check": "check_no_testing",
        "recommendations": [
            {"type": "tool", "id": "vitest", "languages": ["javascript", "typescript"], "reason": "빠르고 ESM 네이티브인 테스트 프레임워크"},
            {"type": "tool", "id": "pytest", "languages": ["python"], "reason": "파이썬 표준 테스트 프레임워크"},
            {"type": "tool", "id": "cargo-nextest", "languages": ["rust"], "reason": "빠른 Rust 테스트 러너"},
            {"type": "workflow", "id": "tdd", "reason": "Superpowers TDD 스킬 활용 권장"},
        ],
    },
    {
        "id": "no_linter",
        "name": "린터 미설정",
        "description": "코드 린터/포매터가 설정되어 있지 않음",
        "severity": "low",
        "check": "check_no_linter",
        "recommendations": [
            {"type": "tool", "id": "eslint+prettier", "languages": ["javascript", "typescript"], "reason": "린트+포맷 표준 조합"},
            {"type": "tool", "id": "ruff", "languages": ["python"], "reason": "빠른 올인원 린터/포매터"},
            {"type": "tool", "id": "golangci-lint", "languages": ["go"], "reason": "Go 표준 린터 통합"},
        ],
    },
    {
        "id": "no_ci",
        "name": "CI/CD 미설정",
        "description": "CI/CD 파이프라인이 설정되어 있지 않음",
        "severity": "medium",
        "check": "check_no_ci",
        "recommendations": [
            {"type": "action", "id": "claude-code-action", "reason": "GitHub Actions에 claude-code-action 추가 권장"},
            {"type": "command", "id": "/harness ci-setup", "reason": "하네스로 CI/CD 설정 가능"},
        ],
    },
    {
        "id": "large_codebase",
        "name": "대규모 코드베이스",
        "description": "파일 수가 많아 서브에이전트/병렬 실행 활용도가 높음",
        "severity": "info",
        "check": "check_large_codebase",
        "recommendations": [
            {"type": "workflow", "id": "parallel-agents", "reason": "서브에이전트/배경 에이전트로 탐색 병렬화"},
            {"type": "config", "id": "worktree-isolation", "reason": "worktree isolation으로 동시 작업 가능"},
        ],
    },
    {
        "id": "database_usage",
        "name": "데이터베이스 사용",
        "description": "데이터베이스를 사용하는 프로젝트",
        "severity": "info",
        "check": "check_database_usage",
        "recommendations": [
            {"type": "mcp", "id": "mcp-postgres", "reason": "PostgreSQL MCP 서버로 DB 탐색 가능"},
            {"type": "mcp", "id": "mcp-sqlite", "reason": "SQLite MCP 서버로 DB 탐색 가능"},
        ],
    },
    {
        "id": "env_secrets",
        "name": "환경변수/시크릿 관리",
        "description": ".env 파일에 시크릿이 있을 수 있음",
        "severity": "medium",
        "check": "check_env_secrets",
        "recommendations": [
            {"type": "security", "id": "deny-env-read", "reason": ".env 파일 읽기를 deny 규칙에 추가 권장"},
            {"type": "hook", "id": "secret-scan", "reason": "PreToolUse 훅으로 시크릿 노출 방지"},
        ],
    },
    {
        "id": "monorepo",
        "name": "모노레포 구조",
        "description": "여러 패키지/서비스가 하나의 저장소에 있음",
        "severity": "info",
        "check": "check_monorepo",
        "recommendations": [
            {"type": "workflow", "id": "agent-teams", "reason": "Agent Teams로 패키지별 병렬 작업 가능"},
            {"type": "config", "id": "sparse-paths", "reason": "sparsePaths로 에이전트별 범위 제한"},
        ],
    },
    {
        "id": "docker_usage",
        "name": "Docker/컨테이너 사용",
        "description": "Docker 또는 컨테이너 설정이 있음",
        "severity": "info",
        "check": "check_docker_usage",
        "recommendations": [
            {"type": "hook", "id": "container-guard", "reason": "컨테이너 빌드/삭제 작업에 안전 가드 추가 권장"},
        ],
    },
    {
        "id": "api_endpoints",
        "name": "API 엔드포인트 패턴",
        "description": "REST/GraphQL API 엔드포인트가 있는 프로젝트",
        "severity": "info",
        "check": "check_api_endpoints",
        "recommendations": [
            {"type": "tool", "id": "openapi-spec", "reason": "API 스펙 문서 자동 생성 도구 추천"},
            {"type": "mcp", "id": "mcp-fetch", "reason": "fetch MCP로 API 테스트 가능"},
        ],
    },
    {
        "id": "session_management",
        "name": "세션 브릿지 미설정",
        "description": "긴 작업에 세션 브릿지가 설정되어 있지 않음",
        "severity": "low",
        "check": "check_session_bridge",
        "recommendations": [
            {"type": "command", "id": "/harness init", "reason": "세션 브릿지 설정으로 세션 간 상태 전달 가능"},
            {"type": "feature", "id": "auto-memory", "reason": "auto-memory 설정 확인 필요"},
        ],
    },
]


# ---------------------------------------------------------------------------
# Pattern checkers
# ---------------------------------------------------------------------------

def check_no_testing(proj_dir: str, lang: str) -> bool:
    """No test framework detected."""
    indicators = {
        "javascript": ["jest.config", "vitest.config", "mocha", ".nycrc", "karma.conf"],
        "typescript": ["jest.config", "vitest.config", "mocha", ".nycrc"],
        "python": ["pytest.ini", "setup.cfg", "pyproject.toml", "tox.ini", "conftest.py"],
        "rust": [],  # Rust has built-in testing
        "go": [],  # Go has built-in testing
    }

    check_files = indicators.get(lang, [])
    if not check_files:
        return False

    for cf in check_files:
        matches = list(Path(proj_dir).rglob(f"*{cf}*"))
        if matches:
            return False

    # Check package.json for test scripts
    pkg = Path(proj_dir) / "package.json"
    if pkg.exists():
        try:
            data = json.loads(pkg.read_text())
            scripts = data.get("scripts", {})
            if "test" in scripts and scripts["test"] not in ["echo", "exit"]:
                return False
        except (json.JSONDecodeError, OSError):
            pass

    # Check for test directories
    for test_dir in ["test", "tests", "__tests__", "spec"]:
        if (Path(proj_dir) / test_dir).is_dir():
            return False

    return True


def check_no_linter(proj_dir: str, lang: str) -> bool:
    """No linter/formatter detected."""
    indicators = {
        "javascript": [".eslintrc", "eslint.config", ".prettierrc", "prettier.config", "biome.json"],
        "typescript": [".eslintrc", "eslint.config", ".prettierrc", "prettier.config", "biome.json", "tsconfig.json"],
        "python": ["ruff.toml", ".flake8", "mypy.ini", ".pylintrc"],
        "go": [],  # gofmt is built-in
        "rust": [],  # clippy is built-in
    }

    check_files = indicators.get(lang, [])
    if not check_files:
        return False

    for cf in check_files:
        matches = list(Path(proj_dir).glob(f"*{cf}*"))
        if matches:
            return False

    # Check pyproject.toml for tool configurations
    pyproject = Path(proj_dir) / "pyproject.toml"
    if pyproject.exists():
        try:
            content = pyproject.read_text()
            if any(t in content for t in ["[tool.ruff]", "[tool.flake8]", "[tool.mypy]", "[tool.black]"]):
                return False
        except OSError:
            pass

    return True


def check_no_ci(proj_dir: str, lang: str) -> bool:
    """No CI/CD pipeline detected."""
    ci_dirs = [".github/workflows", ".gitlab-ci.yml", ".circleci", "Jenkinsfile", ".travis.yml"]
    for ci in ci_dirs:
        if (Path(proj_dir) / ci).exists():
            return False
    return True


def check_large_codebase(proj_dir: str, lang: str) -> bool:
    """Large codebase (>500 source files)."""
    extensions = {
        "javascript": [".js", ".jsx", ".mjs"],
        "typescript": [".ts", ".tsx"],
        "python": [".py"],
        "go": [".go"],
        "rust": [".rs"],
    }
    exts = extensions.get(lang, [".py", ".js", ".ts", ".go", ".rs"])
    count = 0
    for ext in exts:
        count += len(list(Path(proj_dir).rglob(f"*{ext}")))
        if count > 500:
            return True
    return False


def check_database_usage(proj_dir: str, lang: str) -> bool:
    """Project uses databases."""
    indicators = [
        "*.sql", "schema.prisma", "migrations/", "alembic/",
        "sequelize", "knexfile", "typeorm", "drizzle",
    ]
    for ind in indicators:
        if ind.endswith("/"):
            if (Path(proj_dir) / ind.rstrip("/")).is_dir():
                return True
        elif "*" in ind:
            if list(Path(proj_dir).rglob(ind)):
                return True
        else:
            # Check if mentioned in package.json or requirements
            for dep_file in ["package.json", "requirements.txt", "pyproject.toml"]:
                fp = Path(proj_dir) / dep_file
                if fp.exists():
                    try:
                        if ind in fp.read_text():
                            return True
                    except OSError:
                        pass
    return False


def check_env_secrets(proj_dir: str, lang: str) -> bool:
    """Project has .env files that may contain secrets."""
    return (Path(proj_dir) / ".env").exists() or (Path(proj_dir) / ".env.local").exists()


def check_monorepo(proj_dir: str, lang: str) -> bool:
    """Monorepo structure detected."""
    monorepo_indicators = [
        "packages/", "apps/", "services/", "libs/",
        "lerna.json", "pnpm-workspace.yaml", "nx.json",
    ]
    found = 0
    for ind in monorepo_indicators:
        path = Path(proj_dir) / ind.rstrip("/")
        if path.exists():
            found += 1
    return found >= 2


def check_docker_usage(proj_dir: str, lang: str) -> bool:
    """Docker/container configuration detected."""
    return any(
        (Path(proj_dir) / f).exists()
        for f in ["Dockerfile", "docker-compose.yml", "docker-compose.yaml", ".dockerignore"]
    )


def check_api_endpoints(proj_dir: str, lang: str) -> bool:
    """REST/GraphQL API endpoints detected."""
    indicators = {
        "javascript": ["express", "fastify", "koa", "hapi", "nest"],
        "typescript": ["express", "fastify", "nest", "@trpc"],
        "python": ["flask", "fastapi", "django", "starlette", "aiohttp"],
        "go": ["gin", "echo", "chi", "fiber", "gorilla/mux"],
        "rust": ["actix-web", "axum", "rocket", "warp"],
    }

    deps = indicators.get(lang, [])
    for dep_file in ["package.json", "requirements.txt", "pyproject.toml", "go.mod", "Cargo.toml"]:
        fp = Path(proj_dir) / dep_file
        if fp.exists():
            try:
                content = fp.read_text()
                for dep in deps:
                    if dep in content:
                        return True
            except OSError:
                pass
    return False


def check_session_bridge(proj_dir: str, lang: str) -> bool:
    """No session bridge configured."""
    return not (Path(proj_dir) / "SESSION-HANDOFF.md").exists()


# Checker dispatch
CHECKERS = {
    "check_no_testing": check_no_testing,
    "check_no_linter": check_no_linter,
    "check_no_ci": check_no_ci,
    "check_large_codebase": check_large_codebase,
    "check_database_usage": check_database_usage,
    "check_env_secrets": check_env_secrets,
    "check_monorepo": check_monorepo,
    "check_docker_usage": check_docker_usage,
    "check_api_endpoints": check_api_endpoints,
    "check_session_bridge": check_session_bridge,
}


# ---------------------------------------------------------------------------
# Detect language
# ---------------------------------------------------------------------------

def detect_language(proj_dir: str) -> str:
    p = Path(proj_dir)
    if (p / "tsconfig.json").exists():
        return "typescript"
    if (p / "package.json").exists():
        return "javascript"
    if any((p / f).exists() for f in ["requirements.txt", "pyproject.toml", "setup.py"]):
        return "python"
    if (p / "go.mod").exists():
        return "go"
    if (p / "Cargo.toml").exists():
        return "rust"
    return "unknown"


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    import argparse

    parser = argparse.ArgumentParser(description="Detect project patterns and recommend tools")
    parser.add_argument("project_dir", help="Project directory to analyze")
    parser.add_argument("--json", action="store_true", help="JSON output")
    parser.add_argument("--verbose", action="store_true", help="Verbose output")
    parser.add_argument("--language", default=None, help="Override detected language")

    args = parser.parse_args()

    proj_dir = os.path.abspath(args.project_dir)
    if not os.path.isdir(proj_dir):
        print(f"ERROR: Not a directory: {proj_dir}", file=sys.stderr)
        sys.exit(2)

    lang = args.language or detect_language(proj_dir)
    detected_patterns = []

    for pattern in PATTERNS:
        checker_name = pattern["check"]
        checker_fn = CHECKERS.get(checker_name)
        if checker_fn is None:
            continue

        try:
            if checker_fn(proj_dir, lang):
                # Filter recommendations by language
                relevant_recs = []
                for rec in pattern["recommendations"]:
                    rec_langs = rec.get("languages", ["*"])
                    if "*" in rec_langs or lang in rec_langs or "languages" not in rec:
                        relevant_recs.append(rec)

                if relevant_recs:
                    detected_patterns.append({
                        "id": pattern["id"],
                        "name": pattern["name"],
                        "description": pattern["description"],
                        "severity": pattern["severity"],
                        "recommendations": relevant_recs,
                    })
        except Exception as e:
            if args.verbose:
                print(f"WARNING: Checker {checker_name} failed: {e}", file=sys.stderr)

    if args.json:
        result = {
            "project_dir": proj_dir,
            "language": lang,
            "pattern_count": len(detected_patterns),
            "patterns": detected_patterns,
        }
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print("")
        print("  패턴 분석 결과")
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
        print(f"  프로젝트: {proj_dir}")
        print(f"  언어: {lang}")
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")

        if not detected_patterns:
            print("  특이 패턴 없음")
        else:
            for p in detected_patterns:
                sev_icon = {"high": "HIGH", "medium": "MED ", "low": "LOW ", "info": "INFO"}.get(p["severity"], "    ")
                print(f"  [{sev_icon}] {p['name']}")
                print(f"         {p['description']}")
                for rec in p["recommendations"]:
                    print(f"         -> {rec['id']}: {rec['reason']}")
                print()

        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
        print(f"  패턴: {len(detected_patterns)}건")
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")


if __name__ == "__main__":
    main()
