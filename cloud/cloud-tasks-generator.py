#!/usr/bin/env python3
"""
cloud/cloud-tasks-generator.py — Generates Cloud Scheduled Tasks presets per project type.

Builds self-contained Cloud Tasks configurations with schedule, prompt, and env_vars
for use with Anthropic Claude Cloud Scheduled Tasks.

Usage:
    python3 cloud/cloud-tasks-generator.py --project-type api-backend [--json] [--count <n>]
    python3 cloud/cloud-tasks-generator.py --profile <json_file> [--json] [--count <n>]

Exit codes:
    0 = success
    1 = error
    2 = usage error
"""

import json
import sys

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

MIN_INTERVAL_HOURS = 1  # Minimum 1hr between runs per constraint

# ---------------------------------------------------------------------------
# Cloud Tasks presets
# ---------------------------------------------------------------------------

# Each preset defines:
#   name: str — task display name
#   schedule_cron: str — cron expression (must satisfy >= 1hr interval)
#   prompt: str — self-contained task prompt (fresh clone context)
#   env_vars: list[str] — required environment variable names
#   estimated_tokens: int — approximate token usage per run

PRESETS: dict[str, list[dict]] = {
    "data-pipeline-realtime": [
        {
            "name": "의존성 보안 감사 + 취약점 PR 생성",
            "schedule_cron": "0 2 * * *",
            "schedule_description": "매일 오전 2시",
            "prompt": (
                "이 리포지토리의 의존성 보안 취약점을 감사합니다.\n\n"
                "## 목표\n"
                "- requirements.txt / pyproject.toml / package.json 등 의존성 파일 확인\n"
                "- 알려진 취약점 버전 탐지 (CVE 기준)\n"
                "- 안전한 버전으로 업그레이드 가능한 항목 목록화\n\n"
                "## 범위\n"
                "- requirements*.txt, pyproject.toml, package.json, package-lock.json\n"
                "- 최상위 디렉토리 및 서브디렉토리 포함\n\n"
                "## 출력\n"
                "- 취약점이 발견된 경우: claude/security-audit-YYYY-MM-DD 브랜치 생성\n"
                "- 의존성 버전 업데이트 커밋 후 PR 생성\n"
                "- PR 제목: [Security] 의존성 취약점 수정 YYYY-MM-DD\n"
                "- 취약점 없으면: 이슈 생성 없이 종료 (exit 0)\n\n"
                "## 제약\n"
                "- claude/ 접두어 브랜치만 푸시 가능\n"
                "- 자동 머지 금지 — PR 생성 후 리뷰 대기\n"
                "- 실패 시 제목 '[Security Audit Failed] YYYY-MM-DD' 이슈 생성\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 8000,
        },
    ],

    "api-backend": [
        {
            "name": "오픈 이슈 자동 분류 + 라벨링",
            "schedule_cron": "0 * * * *",
            "schedule_description": "매시간",
            "prompt": (
                "이 리포지토리의 오픈 이슈를 분류하고 라벨을 적용합니다.\n\n"
                "## 목표\n"
                "- 라벨 없는 오픈 이슈 탐색\n"
                "- 제목/본문 기반으로 bug/enhancement/question/documentation 라벨 적용\n"
                "- 우선순위(P0~P3) 라벨 추가 (키워드: crash, 500 error → P0)\n\n"
                "## 범위\n"
                "- GitHub Issues API (라벨 없는 이슈, 최신 20개)\n\n"
                "## 출력\n"
                "- 각 이슈에 적절한 라벨 적용\n"
                "- 분류 결과 요약 코멘트 없음 (조용히 라벨만 적용)\n"
                "- 처리한 이슈 수를 stdout에 출력\n\n"
                "## 제약\n"
                "- 이슈 닫기/수정 금지 — 라벨 적용만\n"
                "- 이미 라벨 있는 이슈 건너뜀\n"
                "- 실패 시 이슈 생성 없이 exit 1\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 4000,
        },
    ],

    "web-frontend": [
        {
            "name": "README와 코드 일치 여부 검증",
            "schedule_cron": "0 10 * * *",
            "schedule_description": "매일 오전 10시",
            "prompt": (
                "README.md와 실제 코드의 일치 여부를 검증합니다.\n\n"
                "## 목표\n"
                "- README의 설치/실행 명령어가 실제로 동작하는지 확인\n"
                "- 문서에 언급된 환경 변수가 코드에 실제 존재하는지 확인\n"
                "- API 엔드포인트 문서와 실제 라우팅 코드 비교\n\n"
                "## 범위\n"
                "- README.md, docs/*.md\n"
                "- src/, app/, pages/ 디렉토리의 라우팅 파일\n"
                "- package.json의 scripts 섹션\n\n"
                "## 출력\n"
                "- 불일치 발견 시: 제목 '[Docs] README와 코드 불일치 발견' 이슈 생성\n"
                "- 이슈 본문에 불일치 항목 목록 포함\n"
                "- 불일치 없으면: 이슈 생성 없이 종료\n\n"
                "## 제약\n"
                "- 코드/README 수정 금지 — 이슈 생성만\n"
                "- 실패 시 '[Docs Validator Failed] YYYY-MM-DD' 이슈 생성\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 5000,
        },
    ],

    "automation-bot": [
        {
            "name": "주간 CHANGELOG 자동 생성 + PR",
            "schedule_cron": "0 18 * * 5",
            "schedule_description": "매주 금요일 오후 6시",
            "prompt": (
                "지난 7일간의 병합된 PR을 기반으로 CHANGELOG를 자동 생성합니다.\n\n"
                "## 목표\n"
                "- 지난 7일간 main/master에 병합된 PR 목록 수집\n"
                "- PR 제목/라벨 기반으로 Added/Changed/Fixed/Removed 분류\n"
                "- CHANGELOG.md 상단에 새 항목 추가\n\n"
                "## 범위\n"
                "- GitHub PR API (merged, 최근 7일)\n"
                "- CHANGELOG.md (루트 또는 docs/)\n\n"
                "## 출력\n"
                "- claude/changelog-YYYY-WNN 브랜치 생성\n"
                "- CHANGELOG.md 업데이트 커밋\n"
                "- PR 제목: [Changelog] Week YYYY-WNN 자동 생성\n"
                "- PR 라벨: documentation, automated\n\n"
                "## 제약\n"
                "- claude/ 접두어 브랜치만 푸시\n"
                "- 자동 머지 금지\n"
                "- 병합된 PR이 0개면 빈 섹션 생성하지 않고 종료\n"
                "- 실패 시 '[Changelog Failed] YYYY-WNN' 이슈 생성\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 6000,
        },
    ],

    "ml-service": [
        {
            "name": "테스트 커버리지 보고서 + 미달 시 이슈 생성",
            "schedule_cron": "0 23 * * *",
            "schedule_description": "매일 오후 11시",
            "prompt": (
                "테스트 커버리지를 측정하고 임계값 미달 시 이슈를 생성합니다.\n\n"
                "## 목표\n"
                "- pytest --cov 또는 coverage.py로 커버리지 측정\n"
                "- 전체 커버리지 및 파일별 커버리지 수집\n"
                "- 기준치(80%) 미달 파일 목록화\n\n"
                "## 범위\n"
                "- tests/ 디렉토리의 모든 테스트 파일\n"
                "- src/, model/, pipeline/ 등 소스 디렉토리\n\n"
                "## 출력\n"
                "- 전체 커버리지 < 80%: 제목 '[Coverage] 커버리지 미달 YYYY-MM-DD' 이슈 생성\n"
                "- 이슈 본문에 파일별 커버리지 표 포함\n"
                "- 커버리지 >= 80%: 이슈 생성 없이 stdout에 결과 출력\n\n"
                "## 제약\n"
                "- 코드 수정 금지 — 보고/이슈 생성만\n"
                "- 동일 날짜 중복 이슈 생성 방지 (제목으로 확인)\n"
                "- 실패 시 '[Coverage Failed] YYYY-MM-DD' 이슈 생성\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 7000,
        },
    ],

    "content-agent": [
        {
            "name": "컨텐츠 품질 검사 + 이슈 생성",
            "schedule_cron": "0 9 * * *",
            "schedule_description": "매일 오전 9시",
            "prompt": (
                "생성된 컨텐츠 파일의 품질을 검사하고 문제 시 이슈를 생성합니다.\n\n"
                "## 목표\n"
                "- 마지막 24시간 내 수정된 컨텐츠 파일 탐색\n"
                "- 품질 기준 확인: 맞춤법, 링크 유효성, 이미지 alt 텍스트\n"
                "- 형식 기준 확인: 필수 메타데이터(title, description, date) 존재 여부\n\n"
                "## 범위\n"
                "- content/, posts/, articles/ 디렉토리\n"
                "- .md, .mdx, .json 파일\n\n"
                "## 출력\n"
                "- 품질 문제 발견 시: 제목 '[Content QA] 품질 문제 YYYY-MM-DD' 이슈 생성\n"
                "- 이슈 본문에 파일명/문제 유형 목록 포함\n"
                "- 문제 없으면: 이슈 생성 없이 종료\n\n"
                "## 제약\n"
                "- 컨텐츠 파일 수정 금지 — 이슈 생성만\n"
                "- 외부 URL 링크 유효성 검사 제외 (타임아웃 위험)\n"
                "- 실패 시 '[Content QA Failed] YYYY-MM-DD' 이슈 생성\n"
                "- GitHub 토큰: $GITHUB_TOKEN"
            ),
            "env_vars": ["GITHUB_TOKEN"],
            "estimated_tokens": 5000,
        },
    ],
}

# Generic fallback preset
GENERIC_PRESET = [
    {
        "name": "CI 실패 감지 + 이슈 생성",
        "schedule_cron": "0 * * * *",
        "schedule_description": "매시간",
        "prompt": (
            "최근 CI 실패를 감지하고 이슈를 생성합니다.\n\n"
            "## 목표\n"
            "- GitHub Actions 최근 실패한 워크플로우 실행 확인\n"
            "- 실패 원인 요약\n\n"
            "## 출력\n"
            "- 미해결 실패 발견 시: 이슈 생성\n"
            "- 이미 이슈 존재 시: 코멘트 추가\n\n"
            "## 제약\n"
            "- 코드 수정 금지\n"
            "- GitHub 토큰: $GITHUB_TOKEN"
        ),
        "env_vars": ["GITHUB_TOKEN"],
        "estimated_tokens": 3000,
    },
]

SETUP_GUIDE = {
    "steps": [
        {
            "step": 1,
            "title": "리포지토리 연결",
            "description": "Claude Code Cloud 대시보드에서 GitHub 리포지토리를 연결합니다.",
            "action": "Settings → Repositories → Connect Repository",
        },
        {
            "step": 2,
            "title": "환경 변수 설정",
            "description": "태스크에 필요한 환경 변수를 Cloud 대시보드에 등록합니다.",
            "action": "Settings → Environment Variables → Add Secret",
            "required_vars": ["GITHUB_TOKEN"],
        },
        {
            "step": 3,
            "title": "스케줄 설정",
            "description": "생성된 cron 표현식을 Cloud Scheduled Tasks에 입력합니다.",
            "action": "Tasks → New Task → Schedule (cron)",
            "note": "최소 1시간 간격 필수",
        },
        {
            "step": 4,
            "title": "프롬프트 입력",
            "description": "각 태스크의 prompt 필드를 Cloud Tasks 프롬프트 입력창에 붙여넣습니다.",
            "action": "Tasks → New Task → Prompt",
            "note": "프롬프트는 자기완결적이어야 합니다 — 매번 fresh clone에서 실행됩니다",
        },
        {
            "step": 5,
            "title": "MCP 커넥터 설정 (선택)",
            "description": "GitHub MCP 커넥터를 연결하면 이슈/PR 생성이 더 안정적입니다.",
            "action": "Tasks → New Task → MCP Connectors → GitHub",
        },
    ]
}

ALL_PROJECT_TYPES = list(PRESETS.keys()) + ["generic"]

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    """Parse command-line arguments without argparse (consistent with project style)."""
    args = {
        "project_type": "",
        "profile_file": "",
        "json_output": False,
        "count": 0,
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
        elif a == "--count" and i + 1 < len(argv):
            i += 1
            try:
                args["count"] = int(argv[i])
                if args["count"] < 1:
                    raise ValueError
            except ValueError:
                print(f"Error: --count must be a positive integer, got: {argv[i]}", file=sys.stderr)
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
        "Usage: cloud-tasks-generator.py (--project-type <type> | --profile <json_file>)\n"
        "                                [--json] [--count <max_presets>]\n"
        "\n"
        f"Project types: {', '.join(ALL_PROJECT_TYPES)}",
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
# Validation
# ---------------------------------------------------------------------------


def validate_cron_interval(cron: str) -> bool:
    """
    Validate that cron expression satisfies minimum 1hr interval.
    Checks that minute field is not a wildcard (*/N with N < 60 not checked,
    but bare '*' in minute means every minute — rejected).
    Returns True if valid, False if interval is too frequent.
    """
    parts = cron.strip().split()
    if len(parts) != 5:
        return False
    minute_field = parts[0]
    # Bare '*' means every minute — too frequent
    if minute_field == "*":
        return False
    # */N where N < 60 also too frequent (but we only allow hourly+)
    if minute_field.startswith("*/"):
        try:
            n = int(minute_field[2:])
            # */60 is effectively hourly — accept; anything less is sub-hourly
            # In cron, */N means every N minutes, so only */60 is 1hr
            # We conservatively reject all */N patterns as potentially < 1hr
            _ = n
            return False
        except ValueError:
            return False
    return True


def validate_presets(presets: list[dict]) -> list[str]:
    """Validate preset list, return list of error strings."""
    errors = []
    for i, p in enumerate(presets):
        name = p.get("name", f"preset[{i}]")
        if not p.get("schedule_cron"):
            errors.append(f"{name}: missing schedule_cron")
        elif not validate_cron_interval(p["schedule_cron"]):
            errors.append(f"{name}: cron interval is less than minimum 1hr: {p['schedule_cron']}")
        if not p.get("prompt"):
            errors.append(f"{name}: missing prompt")
        if not isinstance(p.get("env_vars", []), list):
            errors.append(f"{name}: env_vars must be a list")
        if not isinstance(p.get("estimated_tokens", 0), int):
            errors.append(f"{name}: estimated_tokens must be an int")
    return errors


# ---------------------------------------------------------------------------
# Generation
# ---------------------------------------------------------------------------


def generate_presets(project_type: str, max_count: int = 0) -> dict:
    """Generate Cloud Tasks presets for a given project type."""
    preset_list = PRESETS.get(project_type)
    if preset_list is None:
        if project_type != "generic":
            known = ", ".join(sorted(PRESETS.keys()))
            print(
                f"Warning: unknown project type '{project_type}'. "
                f"Using generic fallback. Known types: {known}",
                file=sys.stderr,
            )
        preset_list = GENERIC_PRESET

    # Apply count limit
    if max_count > 0:
        preset_list = preset_list[:max_count]

    return {
        "project_type": project_type,
        "presets": preset_list,
        "setup_guide": SETUP_GUIDE,
        "constraints": {
            "min_interval_hours": MIN_INTERVAL_HOURS,
            "branch_prefix": "claude/",
            "fresh_clone_each_run": True,
            "auto_merge": False,
        },
        "_note": (
            "Each task runs in a fresh clone environment. "
            "Prompts must be self-contained — no session state is shared between runs. "
            "Branch pushes are restricted to 'claude/' prefix."
        ),
    }


# ---------------------------------------------------------------------------
# Text output formatting
# ---------------------------------------------------------------------------


def format_text(result: dict) -> str:
    """Format generation result as human-readable text."""
    lines = []
    pt = result["project_type"]
    presets = result["presets"]
    constraints = result["constraints"]

    lines.append(f"=== Cloud Tasks 프리셋 생성: {pt} ===")
    lines.append("")
    lines.append(f"[제약사항]")
    lines.append(f"  최소 실행 간격: {constraints['min_interval_hours']}시간")
    lines.append(f"  브랜치 접두어: {constraints['branch_prefix']}")
    lines.append(f"  fresh clone: {constraints['fresh_clone_each_run']}")
    lines.append(f"  자동 머지: {'허용' if constraints['auto_merge'] else '금지'}")
    lines.append("")

    lines.append(f"[생성된 프리셋 ({len(presets)}개)]")
    for i, p in enumerate(presets, 1):
        lines.append("")
        lines.append(f"  [{i}] {p['name']}")
        lines.append(f"      스케줄: {p['schedule_cron']}  ({p.get('schedule_description', '')})")
        lines.append(f"      예상 토큰: {p['estimated_tokens']:,}")
        env_vars = p.get("env_vars", [])
        if env_vars:
            lines.append(f"      필요 환경변수: {', '.join(env_vars)}")
        lines.append(f"      프롬프트 미리보기:")
        # Show first 2 lines of prompt
        prompt_lines = p["prompt"].split("\n")
        for pl in prompt_lines[:2]:
            lines.append(f"        {pl}")
        if len(prompt_lines) > 2:
            lines.append(f"        ... ({len(prompt_lines) - 2}줄 더)")

    lines.append("")
    lines.append("[설정 가이드]")
    for step in result["setup_guide"]["steps"]:
        lines.append(f"  {step['step']}. {step['title']}: {step['description']}")

    lines.append("")
    lines.append(result.get("_note", ""))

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

    # Generate presets
    result = generate_presets(project_type, max_count=args["count"])

    # Validate
    errors = validate_presets(result["presets"])
    if errors:
        for err in errors:
            print(f"Validation error: {err}", file=sys.stderr)
        sys.exit(1)

    # Output
    if args["json_output"]:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(format_text(result))


if __name__ == "__main__":
    main()
