#!/usr/bin/env python3
"""
automation/auto-mode-generator.py — Generates Auto Mode profiles based on project type.

Builds the autoMode configuration for .claude/settings.local.json:
  - autoMode.environment: description of the dev environment
  - autoMode.allow: always-allowed commands array
  - autoMode.soft_deny: commands that trigger a warning but can be overridden

Auto Mode requires Team plan or higher.
settings.local.json is personal and MUST NOT be committed to the repo.

Usage:
    python3 automation/auto-mode-generator.py --project-type api-backend [--json] [--dry-run] [--output <path>]
    python3 automation/auto-mode-generator.py --profile <json_file> [--json] [--dry-run] [--output <path>]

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

SETTINGS_LOCAL_FILENAME = "settings.local.json"

# Common allow/soft_deny patterns applied to all project types
COMMON_ALLOW = [
    # reason: safe read-only git operations, never mutate state
    "git status",
    "git diff",
    "git log",
    "git add",
    "git commit",
]

COMMON_SOFT_DENY = [
    # reason: force-push can destroy remote history
    "git push --force",
    # reason: recursive root deletion is catastrophic
    "rm -rf /",
    # reason: pipe-to-shell is a classic RCE vector
    "curl * | bash",
    # reason: direct prod DB access bypasses safety layers
    "프로덕션 데이터베이스 직접 접근",
]

# ---------------------------------------------------------------------------
# Project-type presets
# ---------------------------------------------------------------------------

# Each preset defines:
#   environment: string — describes dev environment context for the classifier
#   allow_extra: list[dict] — {cmd, reason} additional always-allowed commands
#   soft_deny_extra: list[dict] — {cmd, reason} additional warned-but-overridable commands

PRESETS: dict[str, dict] = {
    "api-backend": {
        "environment": (
            "소프트웨어 개발. API 서버 (REST/GraphQL). "
            "로컬 DB 접근 허용. 프로덕션 DB 직접 접근 금지. "
            "신뢰할 수 있는 도메인: localhost, 127.0.0.1."
        ),
        "allow_extra": [
            {"cmd": "npm test", "reason": "단위/통합 테스트 실행 — 읽기 전용 부작용"},
            {"cmd": "pytest", "reason": "Python 테스트 스위트 — 읽기 전용 부작용"},
            {"cmd": "pytest *", "reason": "pytest 옵션 포함 실행"},
            {"cmd": "curl localhost:*", "reason": "로컬 API 엔드포인트 호출 — 외부 트래픽 없음"},
            {"cmd": "curl 127.0.0.1:*", "reason": "로컬 루프백 API 호출"},
            {"cmd": "docker compose up *", "reason": "로컬 서비스 컨테이너 기동"},
            {"cmd": "docker compose down", "reason": "로컬 컨테이너 종료"},
        ],
        "soft_deny_extra": [
            {"cmd": "git push --force", "reason": "원격 브랜치 히스토리 파괴 위험"},
            {"cmd": "psql * -c DROP *", "reason": "DB 스키마 파괴 위험 — 확인 필요"},
            {"cmd": "* DROP DATABASE *", "reason": "데이터베이스 전체 삭제 위험"},
            {"cmd": "프로덕션 DB 직접 접근", "reason": "프로덕션 데이터 변경 위험"},
        ],
    },

    "web-frontend": {
        "environment": (
            "웹 프론트엔드 개발. Node.js / npm 환경. "
            "빌드 도구(webpack, vite, next) 사용. "
            "외부 CDN 접근 허용. 배포 명령은 확인 필요."
        ),
        "allow_extra": [
            {"cmd": "npm test", "reason": "프론트엔드 단위 테스트"},
            {"cmd": "npm test -- *", "reason": "jest/vitest 옵션 포함 테스트"},
            {"cmd": "npm run build", "reason": "빌드 아티팩트 생성 — 로컬 전용"},
            {"cmd": "npm run lint", "reason": "코드 품질 검사 — 파일 변경 없음"},
            {"cmd": "npx *", "reason": "npx 임시 도구 실행"},
            {"cmd": "yarn test", "reason": "yarn 테스트 스위트"},
            {"cmd": "yarn build", "reason": "yarn 빌드"},
            {"cmd": "pnpm test", "reason": "pnpm 테스트 스위트"},
        ],
        "soft_deny_extra": [
            {"cmd": "rm -rf node_modules", "reason": "의존성 전체 삭제 — 재설치 필요"},
            {"cmd": "npm publish", "reason": "패키지 공개 배포 — 확인 필요"},
            {"cmd": "npm run deploy", "reason": "프로덕션 배포 — 확인 필요"},
            {"cmd": "vercel --prod", "reason": "Vercel 프로덕션 배포 — 확인 필요"},
        ],
    },

    "data-pipeline-realtime": {
        "environment": (
            "데이터 파이프라인 개발. 실시간 스트리밍 처리. "
            "로컬 Kafka/Redis/PostgreSQL 접근 허용. "
            "프로덕션 스트림 및 외부 데이터 소스 접근 금지."
        ),
        "allow_extra": [
            {"cmd": "pytest", "reason": "파이프라인 단위 테스트"},
            {"cmd": "pytest *", "reason": "pytest 옵션 포함 실행"},
            {"cmd": "python -m *", "reason": "Python 모듈 직접 실행"},
            {"cmd": "pip install *", "reason": "개발 의존성 설치"},
            {"cmd": "pip install -r requirements*.txt", "reason": "요구사항 파일로 설치"},
        ],
        "soft_deny_extra": [
            {"cmd": "프로덕션 DB 접근", "reason": "프로덕션 데이터 변경 위험"},
            {"cmd": "프로덕션 스트림 직접 쓰기", "reason": "실시간 데이터 오염 위험"},
            {"cmd": "대량 API 호출 *", "reason": "외부 API 과부하/비용 폭증 위험"},
            {"cmd": "kafka-console-producer * --broker-list prod*", "reason": "프로덕션 토픽 쓰기 위험"},
        ],
    },

    "automation-bot": {
        "environment": (
            "자동화 봇 개발. 스케줄러/크론 기반. "
            "로컬 테스트 환경만 허용. "
            "외부 API 인증 토큰 전송 금지. 프로덕션 서비스 호출 확인 필요."
        ),
        "allow_extra": [
            {"cmd": "pytest", "reason": "봇 단위 테스트"},
            {"cmd": "pytest *", "reason": "pytest 옵션 포함"},
            {"cmd": "npm test", "reason": "JS 봇 테스트"},
            {"cmd": "python -m *", "reason": "봇 모듈 직접 실행 (로컬)"},
        ],
        "soft_deny_extra": [
            {"cmd": "외부 API 인증 토큰 전송", "reason": "자격 증명 유출 위험"},
            {"cmd": "curl * Authorization: Bearer *", "reason": "인증 토큰 포함 외부 호출"},
            {"cmd": "프로덕션 서비스 직접 호출", "reason": "프로덕션 영향 위험"},
            {"cmd": "* --token * --env prod*", "reason": "프로덕션 환경 자격 증명 사용"},
        ],
    },

    "ml-service": {
        "environment": (
            "ML 모델 개발 및 서빙. 로컬 GPU/CPU 학습 허용. "
            "pip/conda 패키지 설치 허용. "
            "대규모 데이터 다운로드 및 클라우드 GPU 할당은 확인 필요."
        ),
        "allow_extra": [
            {"cmd": "pytest", "reason": "ML 파이프라인 테스트"},
            {"cmd": "pytest *", "reason": "pytest 옵션 포함"},
            {"cmd": "pip install *", "reason": "ML 라이브러리 설치"},
            {"cmd": "pip install -r requirements*.txt", "reason": "요구사항 파일로 설치"},
            {"cmd": "jupyter nbconvert *", "reason": "노트북 변환 (비대화형)"},
            {"cmd": "python -m *", "reason": "ML 모듈 직접 실행"},
        ],
        "soft_deny_extra": [
            {"cmd": "GPU 리소스 할당 *", "reason": "클라우드 GPU 비용 폭증 위험"},
            {"cmd": "대규모 데이터 다운로드", "reason": "대역폭/스토리지 과다 사용 위험"},
            {"cmd": "aws s3 cp * s3://prod*", "reason": "프로덕션 스토리지 접근 위험"},
            {"cmd": "kubectl apply * --namespace prod*", "reason": "프로덕션 ML 서빙 변경 위험"},
        ],
    },

    "content-agent": {
        "environment": (
            "컨텐츠 에이전트 개발. 텍스트/미디어 생성 및 처리. "
            "로컬 파일 시스템 접근 허용. "
            "외부 게시 서비스 호출은 확인 필요."
        ),
        "allow_extra": [
            {"cmd": "npm test", "reason": "에이전트 테스트"},
            {"cmd": "npm test -- *", "reason": "테스트 옵션 포함"},
            {"cmd": "pytest", "reason": "Python 에이전트 테스트"},
        ],
        "soft_deny_extra": [
            {"cmd": "외부 서비스 호출 (게시)", "reason": "콘텐츠 공개 게시 위험"},
            {"cmd": "curl * POST * content-type: application/json", "reason": "외부 API 데이터 전송 위험"},
            {"cmd": "publish * --live", "reason": "라이브 게시 위험"},
            {"cmd": "twitter post *", "reason": "소셜 미디어 게시 위험"},
        ],
    },
}

# All known project types (presets + generic fallback)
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
        "dry_run": False,
        "output": "",
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--dry-run":
            args["dry_run"] = True
        elif a in ("--project-type", "--type") and i + 1 < len(argv):
            i += 1
            args["project_type"] = argv[i]
        elif a == "--profile" and i + 1 < len(argv):
            i += 1
            args["profile_file"] = argv[i]
        elif a == "--output" and i + 1 < len(argv):
            i += 1
            args["output"] = argv[i]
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
        "Usage: auto-mode-generator.py (--project-type <type> | --profile <json_file>)\n"
        "                              [--json] [--dry-run] [--output <path>]\n"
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
# Auto Mode config generation
# ---------------------------------------------------------------------------


def build_allow_list(preset: dict) -> list[dict]:
    """Build the full allow list: common + preset-specific, each with a reason."""
    result = []

    # Common allow entries
    for cmd in COMMON_ALLOW:
        result.append({
            "command": cmd,
            "reason": "안전한 읽기 전용 git 작업",
        })

    # Preset-specific extra allow entries
    for entry in preset.get("allow_extra", []):
        result.append({
            "command": entry["cmd"],
            "reason": entry["reason"],
        })

    return result


def build_soft_deny_list(preset: dict) -> list[dict]:
    """Build the full soft_deny list: common + preset-specific, each with a reason."""
    result = []

    # Common soft_deny entries
    common_reasons = {
        "git push --force": "원격 브랜치 히스토리 파괴 위험",
        "rm -rf /": "루트 파일시스템 전체 삭제 — 치명적",
        "curl * | bash": "파이프-투-셸 RCE 벡터",
        "프로덕션 데이터베이스 직접 접근": "프로덕션 데이터 변경 위험",
    }
    for cmd in COMMON_SOFT_DENY:
        result.append({
            "command": cmd,
            "reason": common_reasons.get(cmd, "위험한 작업 — 확인 필요"),
        })

    # Preset-specific extra soft_deny entries (skip duplicates already in common)
    common_cmds = set(COMMON_SOFT_DENY)
    for entry in preset.get("soft_deny_extra", []):
        if entry["cmd"] not in common_cmds:
            result.append({
                "command": entry["cmd"],
                "reason": entry["reason"],
            })

    return result


def generate_auto_mode_config(project_type: str) -> dict:
    """Generate the Auto Mode configuration dict for a given project type."""
    preset = PRESETS.get(project_type)
    if preset is None:
        # Generic fallback — minimal safe defaults
        preset = {
            "environment": (
                f"소프트웨어 개발 ({project_type}). "
                "로컬 개발 환경. 외부 서비스 접근은 확인 필요."
            ),
            "allow_extra": [
                {"cmd": "pytest", "reason": "테스트 실행"},
                {"cmd": "npm test", "reason": "테스트 실행"},
            ],
            "soft_deny_extra": [],
        }

    allow_list = build_allow_list(preset)
    soft_deny_list = build_soft_deny_list(preset)

    return {
        "project_type": project_type,
        "autoMode": {
            "environment": preset["environment"],
            "allow": [entry["command"] for entry in allow_list],
            "soft_deny": [entry["command"] for entry in soft_deny_list],
        },
        "_comments": {
            "allow": {entry["command"]: entry["reason"] for entry in allow_list},
            "soft_deny": {entry["command"]: entry["reason"] for entry in soft_deny_list},
        },
        "_note": (
            "Auto Mode requires Team plan or higher. "
            "Place autoMode section in .claude/settings.local.json only — "
            "never in .claude/settings.json (personal, not committed to repo)."
        ),
    }


# ---------------------------------------------------------------------------
# Merge with existing settings.local.json
# ---------------------------------------------------------------------------


def load_existing_settings(path: str) -> dict:
    """Load existing settings.local.json, return empty dict if not present."""
    if not os.path.isfile(path):
        return {}
    try:
        with open(path) as f:
            return json.load(f)
    except (json.JSONDecodeError, OSError):
        return {}


def merge_settings(existing: dict, new_auto_mode: dict) -> dict:
    """
    Merge new autoMode config into existing settings.local.json.

    Strategy:
    - Keep all existing keys outside autoMode unchanged (preserve user customizations).
    - For autoMode.allow: union of existing + new (no duplicates, existing order first).
    - For autoMode.soft_deny: same union strategy.
    - autoMode.environment: prefer existing if set, else use new.
    """
    result = dict(existing)

    existing_am = existing.get("autoMode", {})
    new_am = new_auto_mode

    # environment: preserve existing if non-empty
    env = existing_am.get("environment", "").strip() or new_am["environment"]

    # allow: union, existing first
    existing_allow = existing_am.get("allow", [])
    new_allow = new_am["allow"]
    merged_allow = list(existing_allow)
    existing_allow_set = set(existing_allow)
    for cmd in new_allow:
        if cmd not in existing_allow_set:
            merged_allow.append(cmd)

    # soft_deny: union, existing first
    existing_soft_deny = existing_am.get("soft_deny", [])
    new_soft_deny = new_am["soft_deny"]
    merged_soft_deny = list(existing_soft_deny)
    existing_soft_deny_set = set(existing_soft_deny)
    for cmd in new_soft_deny:
        if cmd not in existing_soft_deny_set:
            merged_soft_deny.append(cmd)

    result["autoMode"] = {
        "environment": env,
        "allow": merged_allow,
        "soft_deny": merged_soft_deny,
    }

    return result


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------


def validate_auto_mode(config: dict) -> list[str]:
    """
    Validate the autoMode config matches Claude Code expectations.
    Returns list of validation error strings (empty = valid).
    """
    errors = []
    am = config.get("autoMode", {})

    if not isinstance(am, dict):
        errors.append("autoMode must be a JSON object")
        return errors

    env = am.get("environment", "")
    if not isinstance(env, str) or not env.strip():
        errors.append("autoMode.environment must be a non-empty string")

    allow = am.get("allow", [])
    if not isinstance(allow, list):
        errors.append("autoMode.allow must be an array")
    else:
        for i, cmd in enumerate(allow):
            if not isinstance(cmd, str):
                errors.append(f"autoMode.allow[{i}] must be a string, got {type(cmd).__name__}")

    soft_deny = am.get("soft_deny", [])
    if not isinstance(soft_deny, list):
        errors.append("autoMode.soft_deny must be an array")
    else:
        for i, cmd in enumerate(soft_deny):
            if not isinstance(cmd, str):
                errors.append(f"autoMode.soft_deny[{i}] must be a string, got {type(cmd).__name__}")

    return errors


# ---------------------------------------------------------------------------
# Output / saving
# ---------------------------------------------------------------------------


def resolve_output_path(output_arg: str, project_cwd: str) -> str:
    """Resolve the output file path for settings.local.json."""
    if output_arg:
        return output_arg
    return os.path.join(project_cwd, ".claude", SETTINGS_LOCAL_FILENAME)


def save_settings(path: str, settings: dict) -> None:
    """Write settings to path, creating parent directories as needed."""
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(path, "w") as f:
        json.dump(settings, f, ensure_ascii=False, indent=2)
        f.write("\n")


# ---------------------------------------------------------------------------
# Text output formatting
# ---------------------------------------------------------------------------


def format_text(config: dict, merged_settings: dict | None, output_path: str, dry_run: bool, merged: bool) -> str:
    """Format generation result as human-readable text."""
    lines = []
    pt = config["project_type"]
    am = config["autoMode"]

    lines.append(f"=== Auto Mode 프로파일 생성: {pt} ===")
    lines.append("")
    lines.append(f"[환경 설명]")
    lines.append(f"  {am['environment']}")
    lines.append("")

    lines.append(f"[허용 명령 ({len(am['allow'])}개)]")
    comments = config.get("_comments", {}).get("allow", {})
    for cmd in am["allow"]:
        reason = comments.get(cmd, "")
        if reason:
            lines.append(f"  + {cmd}  # {reason}")
        else:
            lines.append(f"  + {cmd}")
    lines.append("")

    lines.append(f"[경고 명령 — soft_deny ({len(am['soft_deny'])}개)]")
    sd_comments = config.get("_comments", {}).get("soft_deny", {})
    for cmd in am["soft_deny"]:
        reason = sd_comments.get(cmd, "")
        if reason:
            lines.append(f"  ~ {cmd}  # {reason}")
        else:
            lines.append(f"  ~ {cmd}")
    lines.append("")

    if dry_run:
        lines.append(f"[DRY RUN] 출력 경로: {output_path}")
        lines.append("  (--dry-run 모드: 파일에 저장하지 않음)")
    else:
        if merged:
            lines.append(f"[저장 완료] 기존 설정과 병합하여 저장: {output_path}")
        else:
            lines.append(f"[저장 완료] {output_path}")
        lines.append("")
        lines.append("주의: settings.local.json은 개인 파일입니다. 절대 git commit하지 마세요.")

    lines.append("")
    lines.append(config.get("_note", ""))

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

    if project_type not in PRESETS and project_type != "generic":
        known = ", ".join(sorted(PRESETS.keys()))
        print(
            f"Warning: unknown project type '{project_type}'. "
            f"Using generic fallback. Known types: {known}",
            file=sys.stderr,
        )

    # Generate Auto Mode config
    config = generate_auto_mode_config(project_type)

    # Validate
    errors = validate_auto_mode({"autoMode": config["autoMode"]})
    if errors:
        for err in errors:
            print(f"Validation error: {err}", file=sys.stderr)
        sys.exit(1)

    # Resolve output path
    project_cwd = os.getcwd()
    output_path = resolve_output_path(args["output"], project_cwd)

    # Load existing settings.local.json and merge
    existing = load_existing_settings(output_path)
    merged_settings = merge_settings(existing, config["autoMode"])
    was_merged = bool(existing)

    # Save (unless dry-run)
    if not args["dry_run"]:
        save_settings(output_path, merged_settings)

    # Output
    if args["json_output"]:
        output_data = {
            "project_type": project_type,
            "config": config,
            "merged_settings": merged_settings,
            "output_path": output_path,
            "dry_run": args["dry_run"],
            "merged_with_existing": was_merged,
            "validation": "ok",
        }
        print(json.dumps(output_data, ensure_ascii=False, indent=2))
    else:
        print(format_text(config, merged_settings, output_path, args["dry_run"], was_merged))


if __name__ == "__main__":
    main()
