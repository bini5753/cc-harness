#!/usr/bin/env python3
"""
cloud/github-action-generator.py — Generates claude-code-action GitHub Actions workflow YAML.

Builds a GitHub Actions workflow file that uses anthropics/claude-code-action
to automatically fix CI failures based on project type and trigger event.

Usage:
    python3 cloud/github-action-generator.py --project-type api-backend [--json] [--output <path>] [--trigger <check_suite|pull_request|push>]
    python3 cloud/github-action-generator.py --profile <json_file> [--json] [--output <path>] [--trigger <check_suite|pull_request|push>]

Exit codes:
    0 = success
    1 = error
    2 = usage error
"""

import json
import os
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

DEFAULT_TRIGGER = "check_suite"
VALID_TRIGGERS = ["check_suite", "pull_request", "push"]
ACTION_VERSION = "v1"
CHECKOUT_VERSION = "v4"

# ---------------------------------------------------------------------------
# Project-type workflow templates
# ---------------------------------------------------------------------------

# Each template defines:
#   prompt: str — Claude prompt for the auto-fix task
#   trigger_conditions: dict — per-trigger job conditions
#   allowed_paths: list[str] — files Claude may modify
#   denied_paths: list[str] — files Claude must not modify
#   max_retries: int — max auto-fix attempts per branch

TEMPLATES: dict[str, dict] = {
    "api-backend": {
        "description": "API 서버 — 테스트 실패 및 린트 오류 자동 수정",
        "prompt": (
            "CI가 실패했습니다. 다음 순서로 수정하세요:\n"
            "1. 실패한 테스트 로그를 확인합니다\n"
            "2. 테스트 실패 원인을 분석합니다 (코드 버그 vs 테스트 설정 오류)\n"
            "3. 소스 코드 또는 테스트 코드를 수정합니다\n"
            "4. 린트 오류가 있으면 함께 수정합니다\n\n"
            "수정 가능 경로: src/, tests/, *.config.js, *.config.ts\n"
            "수정 금지: .env*, secrets/, *.lock 파일\n"
            "브랜치: claude/fix-{실패_워크플로우명}-{날짜} 형식으로 생성\n"
            "PR 제목: [Auto-Fix] CI 실패 수정 - {실패_원인_요약}"
        ),
        "allowed_paths": ["src/", "tests/", "*.config.js", "*.config.ts", "*.config.mjs"],
        "denied_paths": [".env*", "secrets/", "*.lock", "*.pem", "*.key"],
        "max_retries": 3,
    },

    "web-frontend": {
        "description": "웹 프론트엔드 — 빌드 오류 및 타입 체크 실패 자동 수정",
        "prompt": (
            "CI가 실패했습니다. 다음 순서로 수정하세요:\n"
            "1. 빌드 오류 로그를 확인합니다\n"
            "2. TypeScript 타입 오류를 수정합니다\n"
            "3. 빌드 설정 오류가 있으면 수정합니다\n"
            "4. ESLint/Prettier 오류를 수정합니다\n\n"
            "수정 가능 경로: src/, app/, pages/, components/, *.config.*, tsconfig.json\n"
            "수정 금지: .env*, *.lock, public/\n"
            "브랜치: claude/fix-{실패_워크플로우명}-{날짜} 형식으로 생성\n"
            "PR 제목: [Auto-Fix] 빌드/타입 오류 수정 - {실패_원인_요약}"
        ),
        "allowed_paths": [
            "src/", "app/", "pages/", "components/",
            "*.config.js", "*.config.ts", "*.config.mjs",
            "tsconfig.json", "tsconfig.*.json",
        ],
        "denied_paths": [".env*", "*.lock", "public/", "*.pem", "*.key"],
        "max_retries": 3,
    },

    "data-pipeline-realtime": {
        "description": "데이터 파이프라인 — 데이터 유효성 검사 실패 자동 수정",
        "prompt": (
            "CI가 실패했습니다. 다음 순서로 수정하세요:\n"
            "1. 데이터 유효성 검사 오류 로그를 확인합니다\n"
            "2. 스키마 불일치 또는 타입 오류를 수정합니다\n"
            "3. 파이프라인 테스트 실패를 수정합니다\n"
            "4. 의존성 오류가 있으면 requirements.txt를 업데이트합니다\n\n"
            "수정 가능 경로: src/, pipeline/, tests/, requirements*.txt, pyproject.toml\n"
            "수정 금지: .env*, secrets/, *.lock, data/\n"
            "브랜치: claude/fix-{실패_워크플로우명}-{날짜} 형식으로 생성\n"
            "PR 제목: [Auto-Fix] 파이프라인 오류 수정 - {실패_원인_요약}"
        ),
        "allowed_paths": ["src/", "pipeline/", "tests/", "requirements*.txt", "pyproject.toml"],
        "denied_paths": [".env*", "secrets/", "*.lock", "data/", "*.pem", "*.key"],
        "max_retries": 2,
    },

    "generic": {
        "description": "일반 — CI 실패 자동 수정",
        "prompt": (
            "CI가 실패했습니다. 오류를 분석하고 수정하세요.\n\n"
            "1. 실패 로그를 확인합니다\n"
            "2. 오류 원인을 파악합니다\n"
            "3. 소스 코드를 수정합니다\n\n"
            "수정 금지: .env*, secrets/, *.lock, *.pem, *.key\n"
            "브랜치: claude/fix-{실패_워크플로우명}-{날짜} 형식으로 생성\n"
            "PR 제목: [Auto-Fix] CI 실패 수정 - {실패_원인_요약}"
        ),
        "allowed_paths": ["src/", "tests/"],
        "denied_paths": [".env*", "secrets/", "*.lock", "*.pem", "*.key"],
        "max_retries": 3,
    },
}

ALL_PROJECT_TYPES = list(TEMPLATES.keys())

# ---------------------------------------------------------------------------
# YAML generation
# ---------------------------------------------------------------------------


def _indent(text: str, spaces: int) -> str:
    """Indent all lines of text by given spaces."""
    prefix = " " * spaces
    return "\n".join(prefix + line if line.strip() else line for line in text.split("\n"))


def generate_workflow_yaml(project_type: str, trigger: str, template: dict) -> str:
    """Generate GitHub Actions workflow YAML string."""
    pt_display = project_type.replace("-", " ").title()
    description = template["description"]
    prompt = template["prompt"]
    max_retries = template["max_retries"]

    # Trigger-specific configuration
    if trigger == "check_suite":
        on_block = (
            "on:\n"
            "  check_suite:\n"
            "    types: [completed]\n"
        )
        job_condition = "if: ${{ github.event.check_suite.conclusion == 'failure' }}"
    elif trigger == "pull_request":
        on_block = (
            "on:\n"
            "  pull_request:\n"
            "    types: [opened, synchronize, reopened]\n"
        )
        job_condition = "if: ${{ failure() }}"
    elif trigger == "push":
        on_block = (
            "on:\n"
            "  push:\n"
            "    branches: ['main', 'master', 'develop']\n"
        )
        job_condition = "if: ${{ failure() }}"
    else:
        job_condition = "if: ${{ failure() }}"
        on_block = f"on:\n  {trigger}:\n"

    # Prompt as YAML block scalar — indent each line
    prompt_lines = prompt.replace('"', '\\"').split("\n")
    prompt_yaml_lines = ["          prompt: |"]
    for line in prompt_lines:
        prompt_yaml_lines.append(f"            {line}" if line else "")
    prompt_block = "\n".join(prompt_yaml_lines)

    yaml_parts = [
        f"# Claude Code Auto-Fix — {pt_display}",
        f"# {description}",
        f"# Generated by cloud/github-action-generator.py",
        f"# Project type: {project_type} | Trigger: {trigger}",
        "#",
        "# Requirements:",
        "#   - ANTHROPIC_API_KEY secret must be set in repository settings",
        "#   - GITHUB_TOKEN is automatically provided by GitHub Actions",
        "",
        f"name: Claude Code Auto-Fix ({pt_display})",
        "",
        on_block.rstrip(),
        "",
        "# Prevent multiple auto-fix runs from stacking up",
        "concurrency:",
        "  group: claude-auto-fix-${{ github.ref }}",
        "  cancel-in-progress: true",
        "",
        "jobs:",
        "  auto-fix:",
        f"    {job_condition}",
        "    runs-on: ubuntu-latest",
        "",
        "    # Limit auto-fix retries to avoid infinite loops",
        f"    # Max retries: {max_retries} (configured for {project_type})",
        "",
        "    steps:",
        "      - name: Checkout repository",
        f"        uses: actions/checkout@{CHECKOUT_VERSION}",
        "        with:",
        "          fetch-depth: 0  # Full history for context",
        "",
        "      - name: Run Claude Code Auto-Fix",
        f"        uses: anthropics/claude-code-action@{ACTION_VERSION}",
        "        with:",
        "          anthropic_api_key: ${{ secrets.ANTHROPIC_API_KEY }}",
    ]

    # Add prompt block
    yaml_parts.append(prompt_block)

    yaml_parts += [
        "          # Branch naming: claude/ prefix required",
        "          branch_prefix: claude/fix-",
        "          # Create PR after fix — do not auto-merge",
        "          create_pr: true",
        "          auto_merge: false",
        "",
        "      - name: Comment on failure",
        "        if: ${{ failure() }}",
        "        uses: actions/github-script@v7",
        "        with:",
        "          script: |",
        "            github.rest.issues.create({",
        "              owner: context.repo.owner,",
        "              repo: context.repo.repo,",
        "              title: '[Auto-Fix Failed] ' + new Date().toISOString().split('T')[0],",
        "              body: 'Claude Auto-Fix could not resolve the CI failure. Manual review required.',",
        "              labels: ['auto-fix-failed', 'needs-review']",
        "            })",
    ]

    return "\n".join(yaml_parts) + "\n"


# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    """Parse command-line arguments without argparse (consistent with project style)."""
    args = {
        "project_type": "",
        "profile_file": "",
        "json_output": False,
        "output": "",
        "trigger": DEFAULT_TRIGGER,
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a in ("--project-type", "--type") and i + 1 < len(argv):
            i += 1
            args["project_type"] = argv[i]
        elif a == "--profile" and i + 1 < len(argv):
            i += 1
            args["profile_file"] = argv[i]
        elif a == "--output" and i + 1 < len(argv):
            i += 1
            args["output"] = argv[i]
        elif a == "--trigger" and i + 1 < len(argv):
            i += 1
            args["trigger"] = argv[i]
            if args["trigger"] not in VALID_TRIGGERS:
                print(
                    f"Error: --trigger must be one of: {', '.join(VALID_TRIGGERS)}, "
                    f"got: {args['trigger']}",
                    file=sys.stderr,
                )
                sys.exit(2)
        elif a.startswith("-"):
            print(f"Unknown flag: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        else:
            print(f"Unexpected argument: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        i += 1

    if not args["project_type"] and not args["profile_file"]:
        print("Error: --project-type or --profile is required.", file=sys.stderr)
        _print_usage()
        sys.exit(2)

    return args


def _print_usage():
    print(
        "Usage: github-action-generator.py (--project-type <type> | --profile <json_file>)\n"
        "                                  [--json] [--output <path>]\n"
        "                                  [--trigger <check_suite|pull_request|push>]\n"
        "\n"
        f"Project types: {', '.join(ALL_PROJECT_TYPES)}\n"
        f"Triggers: {', '.join(VALID_TRIGGERS)} (default: {DEFAULT_TRIGGER})",
        file=sys.stderr,
    )


# ---------------------------------------------------------------------------
# Profile loading
# ---------------------------------------------------------------------------


def load_profile_file(path: str) -> dict:
    """Load project profile from JSON file."""
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        print(f"Error: profile file not found: {path}", file=sys.stderr)
        sys.exit(1)
    except json.JSONDecodeError as e:
        print(f"Error: invalid JSON in profile file: {e}", file=sys.stderr)
        sys.exit(1)


def extract_project_type(profile: dict) -> str:
    """Extract project_type from a profile dict."""
    return profile.get("project_type", "generic")


# ---------------------------------------------------------------------------
# Saving
# ---------------------------------------------------------------------------


def save_workflow(path: str, content: str) -> None:
    """Write workflow YAML to path, creating parent directories as needed."""
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(path, "w") as f:
        f.write(content)


def resolve_output_path(output_arg: str, project_type: str) -> str:
    """Resolve the output file path for the workflow YAML."""
    if output_arg:
        return output_arg
    return os.path.join(".github", "workflows", f"claude-auto-fix-{project_type}.yml")


# ---------------------------------------------------------------------------
# Text output formatting
# ---------------------------------------------------------------------------


def format_text(project_type: str, trigger: str, template: dict, output_path: str, yaml: str) -> str:
    """Format generation result as human-readable text."""
    lines = []
    lines.append(f"=== GitHub Actions 워크플로우 생성: {project_type} ===")
    lines.append("")
    lines.append(f"[설정]")
    lines.append(f"  프로젝트 타입: {project_type}")
    lines.append(f"  설명: {template['description']}")
    lines.append(f"  트리거: {trigger}")
    lines.append(f"  최대 재시도: {template['max_retries']}회")
    lines.append("")
    lines.append(f"[허용 수정 경로]")
    for p in template["allowed_paths"]:
        lines.append(f"  + {p}")
    lines.append("")
    lines.append(f"[수정 금지 경로]")
    for p in template["denied_paths"]:
        lines.append(f"  - {p}")
    lines.append("")
    lines.append(f"[저장 완료] {output_path}")
    lines.append("")
    lines.append("다음 단계:")
    lines.append("  1. repository secrets에 ANTHROPIC_API_KEY 등록")
    lines.append("  2. 워크플로우 파일을 git commit 및 push")
    lines.append("  3. GitHub Actions에서 워크플로우 활성화 확인")
    lines.append("")
    lines.append("주의: auto_merge는 항상 false로 설정되어 있습니다. PR 생성 후 수동 리뷰 필요.")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])

    # Determine project type
    if args["profile_file"]:
        profile = load_profile_file(args["profile_file"])
        project_type = extract_project_type(profile)
    else:
        project_type = args["project_type"].lower()

    # Get template (fallback to generic)
    template = TEMPLATES.get(project_type)
    if template is None:
        known = ", ".join(sorted(TEMPLATES.keys()))
        print(
            f"Warning: unknown project type '{project_type}'. "
            f"Using generic template. Known types: {known}",
            file=sys.stderr,
        )
        template = TEMPLATES["generic"]

    trigger = args["trigger"]

    # Generate YAML
    yaml_content = generate_workflow_yaml(project_type, trigger, template)

    # Resolve output path
    output_path = resolve_output_path(args["output"], project_type)

    # Save file
    save_workflow(output_path, yaml_content)

    # Output
    if args["json_output"]:
        output_data = {
            "project_type": project_type,
            "trigger": trigger,
            "output_path": output_path,
            "template": {
                "description": template["description"],
                "allowed_paths": template["allowed_paths"],
                "denied_paths": template["denied_paths"],
                "max_retries": template["max_retries"],
            },
            "yaml": yaml_content,
        }
        print(json.dumps(output_data, ensure_ascii=False, indent=2))
    else:
        print(format_text(project_type, trigger, template, output_path, yaml_content))
        print()
        print("--- Generated YAML ---")
        print(yaml_content)


if __name__ == "__main__":
    main()
