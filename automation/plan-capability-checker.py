#!/usr/bin/env python3
"""
automation/plan-capability-checker.py — Claude Code 플랜별 기능 가용성 검사기.

플랜 유형에 따라 어떤 Claude Code 기능을 사용할 수 있는지 확인하고,
사용 불가능한 기능에 대한 대안을 제안한다.

지원 플랜: free, pro, max5, max20, team, enterprise
지원 기능:
  auto_mode, code_review, cloud_scheduled_tasks, cloud_auto_fix,
  agent_teams, context_1m, remote_control, desktop_scheduled_tasks, batch

Usage:
    python3 automation/plan-capability-checker.py [--plan <type>]
    python3 automation/plan-capability-checker.py --plan team --json
    python3 automation/plan-capability-checker.py --plan max20 --suggest
    python3 automation/plan-capability-checker.py --check auto-mode
    python3 automation/plan-capability-checker.py --plan free --check agent-teams --suggest

Exit codes:
    0 = 확인 완료
    1 = 오류
    2 = 사용법 오류
"""

import json
import os
import subprocess
import sys

# ---------------------------------------------------------------------------
# 상수 — 플랜 및 기능 정의
# ---------------------------------------------------------------------------

VALID_PLANS = ("free", "pro", "max5", "max20", "team", "enterprise")

# 기능별 최소 요구 플랜 (낮은 인덱스 = 더 낮은 티어)
# 값: 기능을 사용할 수 있는 플랜 집합
FEATURE_AVAILABILITY: dict[str, dict] = {
    "auto_mode": {
        "label": "Auto Mode",
        "plans": {"team", "enterprise"},
        "plan_required": "Team",
        "plan_required_ko": "Team+ 필요",
    },
    "code_review": {
        "label": "Code Review",
        "plans": {"team", "enterprise"},
        "plan_required": "Team",
        "plan_required_ko": "Team+ 필요",
    },
    "cloud_scheduled_tasks": {
        "label": "Cloud Scheduled Tasks",
        "plans": {"free", "pro", "max5", "max20", "team", "enterprise"},
        "plan_required": "Free",
        "plan_required_ko": "전체 플랜",
    },
    "cloud_auto_fix": {
        "label": "Cloud Auto-Fix",
        "plans": {"free", "pro", "max5", "max20", "team", "enterprise"},
        "plan_required": "Free",
        "plan_required_ko": "전체 플랜",
    },
    "agent_teams": {
        "label": "Agent Teams",
        "plans": {"max20", "team", "enterprise"},
        "plan_required": "Max 20x",
        "plan_required_ko": "Max 20x+ 필요",
    },
    "context_1m": {
        "label": "1M 컨텍스트",
        "plans": {"max5", "max20", "team", "enterprise"},
        "plan_required": "Max 5x",
        "plan_required_ko": "Max 5x+ 필요",
    },
    "remote_control": {
        "label": "Remote Control",
        "plans": {"pro", "max5", "max20", "team", "enterprise"},
        "plan_required": "Pro",
        "plan_required_ko": "Pro+ 필요",
    },
    "desktop_scheduled_tasks": {
        "label": "Desktop Scheduled Tasks",
        "plans": {"max5", "max20", "team", "enterprise"},
        "plan_required": "Max 5x",
        "plan_required_ko": "Max 5x+ 필요",
    },
    "batch": {
        "label": "/batch",
        "plans": {"max20", "team", "enterprise"},
        "plan_required": "Max 20x",
        "plan_required_ko": "Max 20x+ 필요",
    },
}

# --check 인수에서 사용할 수 있는 별칭 → 내부 키 매핑
FEATURE_ALIASES: dict[str, str] = {
    "auto-mode": "auto_mode",
    "auto_mode": "auto_mode",
    "code-review": "code_review",
    "code_review": "code_review",
    "cloud-scheduled-tasks": "cloud_scheduled_tasks",
    "cloud_scheduled_tasks": "cloud_scheduled_tasks",
    "cloud-auto-fix": "cloud_auto_fix",
    "cloud_auto_fix": "cloud_auto_fix",
    "agent-teams": "agent_teams",
    "agent_teams": "agent_teams",
    "context-1m": "context_1m",
    "context_1m": "context_1m",
    "1m-context": "context_1m",
    "remote-control": "remote_control",
    "remote_control": "remote_control",
    "desktop-scheduled-tasks": "desktop_scheduled_tasks",
    "desktop_scheduled_tasks": "desktop_scheduled_tasks",
    "batch": "batch",
}

# 플랜 표시 이름
PLAN_LABELS: dict[str, str] = {
    "free": "Free",
    "pro": "Pro",
    "max5": "Max 5x",
    "max20": "Max 20x",
    "team": "Team",
    "enterprise": "Enterprise",
    "unknown": "Unknown",
}

# 기능 대안 제안
FEATURE_SUGGESTIONS: dict[str, dict] = {
    "auto_mode": {
        "title": "Auto Mode 대안",
        "alternatives": [
            "acceptEdits: true + hooks를 활용한 반자동화",
            "PreToolUse/PostToolUse 훅으로 자동 승인 로직 구현",
            "automation/auto-mode-generator.py로 커스텀 설정 생성",
        ],
    },
    "code_review": {
        "title": "Code Review 대안",
        "alternatives": [
            "커스텀 code-reviewer 에이전트 구현 (skills/ 디렉토리)",
            "/project:code-review 커맨드로 수동 리뷰 트리거",
            "PreCommit 훅에 리뷰 로직 삽입",
        ],
    },
    "agent_teams": {
        "title": "Agent Teams 대안",
        "alternatives": [
            "서브에이전트 + 백그라운드 에이전트 조합으로 병렬 처리",
            "Claude API를 통한 다중 에이전트 오케스트레이션",
            "순차 실행 방식으로 독립 태스크 분할 처리",
        ],
    },
    "context_1m": {
        "title": "1M 컨텍스트 대안",
        "alternatives": [
            "공격적 컴팩션 전략: /compact 조기 트리거 (50% 이하)",
            "CLAUDE.md에 핵심 컨텍스트만 유지, 세부사항 외부화",
            "태스크를 더 작은 단위로 분할하여 컨텍스트 절감",
        ],
    },
    "remote_control": {
        "title": "Remote Control 대안",
        "alternatives": [
            "로컬 CLI 스크립트 + cron으로 자동화",
            "Cloud Scheduled Tasks로 클라우드 트리거 사용",
        ],
    },
    "desktop_scheduled_tasks": {
        "title": "Desktop Scheduled Tasks 대안",
        "alternatives": [
            "/loop 명령으로 세션 내 반복 작업 처리",
            "Cloud Scheduled Tasks로 클라우드에서 실행",
            "시스템 cron + claude CLI 조합으로 대체",
        ],
    },
    "batch": {
        "title": "/batch 대안",
        "alternatives": [
            "bash 스크립트로 sequential batch 구현",
            "Cloud Tasks를 활용한 병렬 처리",
        ],
    },
}

# ---------------------------------------------------------------------------
# 플랜 감지
# ---------------------------------------------------------------------------


def detect_plan_from_env() -> tuple[str, str]:
    """
    환경변수 CLAUDE_CODE_PLAN에서 플랜을 감지한다.
    반환: (plan, method)
    """
    val = os.environ.get("CLAUDE_CODE_PLAN", "").strip().lower()
    if val and val in VALID_PLANS:
        return val, "env"
    return "", ""


def detect_plan_from_cli() -> tuple[str, str]:
    """
    claude --version 출력에서 플랜 힌트를 탐지한다.
    실패 시 빈 문자열 반환.
    반환: (plan, method)
    """
    try:
        result = subprocess.run(
            ["claude", "--version"],
            capture_output=True,
            text=True,
            timeout=5,
        )
        output = (result.stdout + result.stderr).lower()
        # 출력에서 플랜 키워드 탐지
        for plan in VALID_PLANS:
            if plan in output:
                return plan, "cli_probe"
        # "max" 키워드 탐지 (구체적 버전 불명)
        if "max" in output:
            return "max20", "cli_probe_partial"
        if "enterprise" in output:
            return "enterprise", "cli_probe"
        if "team" in output:
            return "team", "cli_probe"
    except (FileNotFoundError, subprocess.TimeoutExpired, OSError):
        pass
    return "", ""


def resolve_plan(explicit_plan: str) -> tuple[str, str]:
    """
    우선순위에 따라 플랜을 결정한다:
      1. --plan 인수 (explicit)
      2. CLAUDE_CODE_PLAN 환경변수 (env)
      3. claude --version CLI 탐지 (cli_probe)
      4. unknown 폴백

    반환: (plan, detected_method)
    """
    if explicit_plan:
        return explicit_plan, "explicit"

    plan, method = detect_plan_from_env()
    if plan:
        return plan, method

    plan, method = detect_plan_from_cli()
    if plan:
        return plan, method

    return "unknown", "fallback"


# ---------------------------------------------------------------------------
# 기능 가용성 확인
# ---------------------------------------------------------------------------


def check_features(plan: str, feature_filter: str | None = None) -> dict[str, dict]:
    """
    지정된 플랜에서 각 기능의 가용성을 확인한다.

    feature_filter: 특정 기능만 확인 (None이면 전체)
    반환: {feature_key: {"available": bool, "plan_required": str, "label": str}}
    """
    result: dict[str, dict] = {}

    if feature_filter:
        key = FEATURE_ALIASES.get(feature_filter)
        if key is None:
            return {}
        features_to_check = {key: FEATURE_AVAILABILITY[key]}
    else:
        features_to_check = FEATURE_AVAILABILITY

    for key, info in features_to_check.items():
        available = plan in info["plans"] if plan != "unknown" else None
        result[key] = {
            "available": available,
            "plan_required": info["plan_required"],
            "label": info["label"],
        }

    return result


# ---------------------------------------------------------------------------
# 제안 생성
# ---------------------------------------------------------------------------


def build_suggestions(features: dict[str, dict]) -> list[dict]:
    """
    사용 불가능한 기능에 대한 대안 제안 목록을 생성한다.
    """
    suggestions = []
    for key, info in features.items():
        if info["available"] is False and key in FEATURE_SUGGESTIONS:
            sug = FEATURE_SUGGESTIONS[key]
            suggestions.append({
                "feature": key,
                "label": info["label"],
                "title": sug["title"],
                "alternatives": sug["alternatives"],
            })
    return suggestions


# ---------------------------------------------------------------------------
# 결과 집계
# ---------------------------------------------------------------------------


def build_result(
    plan: str,
    detected_method: str,
    features: dict[str, dict],
    include_suggestions: bool,
) -> dict:
    """전체 결과 dict를 조립한다."""
    unavailable = [k for k, v in features.items() if v["available"] is False]
    unknown_avail = [k for k, v in features.items() if v["available"] is None]

    suggestions = build_suggestions(features) if include_suggestions else []

    return {
        "plan": plan,
        "plan_label": PLAN_LABELS.get(plan, plan),
        "detected_method": detected_method,
        "features": features,
        "available_count": len(features) - len(unavailable) - len(unknown_avail),
        "unavailable_count": len(unavailable),
        "unknown_count": len(unknown_avail),
        "total_features": len(features),
        "suggestions": suggestions,
    }


# ---------------------------------------------------------------------------
# 텍스트 출력 포맷
# ---------------------------------------------------------------------------


def format_text(result: dict) -> str:
    lines = []
    plan_label = result["plan_label"]

    lines.append(f"=== 플랜 기능 확인: {plan_label} ===")

    method_labels = {
        "explicit": "--plan 인수로 지정됨",
        "env": "환경변수 CLAUDE_CODE_PLAN에서 감지됨",
        "cli_probe": "claude CLI 탐지",
        "cli_probe_partial": "claude CLI 탐지 (부분)",
        "fallback": "감지 실패 — 기본값 사용",
    }
    method = result["detected_method"]
    if method != "explicit":
        lines.append(f"(감지 방법: {method_labels.get(method, method)})")

    lines.append("")

    features = result["features"]
    for key, info in features.items():
        plan_req_ko = FEATURE_AVAILABILITY[key]["plan_required_ko"]
        label = info["label"]
        avail = info["available"]

        if avail is True:
            mark = "\u2705"
        elif avail is False:
            mark = "\u274c"
        else:
            mark = "?"

        lines.append(f"{mark} {label} ({plan_req_ko})")

    lines.append("")

    total = result["total_features"]
    avail_count = result["available_count"]
    unavail_count = result["unavailable_count"]
    unknown_count = result["unknown_count"]

    if unknown_count == total:
        lines.append(f"플랜을 감지할 수 없어 기능 가용성을 확인하지 못했습니다.")
        lines.append(f"--plan <플랜> 또는 환경변수 CLAUDE_CODE_PLAN을 설정하세요.")
    else:
        lines.append(f"사용 가능: {avail_count}/{total} 기능")

    suggestions = result.get("suggestions", [])
    if suggestions:
        lines.append("")
        lines.append("[대안 제안]")
        for sug in suggestions:
            lines.append(f"  {sug['label']} 사용 불가 — {sug['title']}:")
            for alt in sug["alternatives"]:
                lines.append(f"    • {alt}")

    return "\n".join(lines)


# ---------------------------------------------------------------------------
# 인수 파싱
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    args: dict = {
        "plan": "",
        "json_output": False,
        "check_feature": None,
        "suggest": False,
    }

    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--suggest":
            args["suggest"] = True
        elif a == "--plan" and i + 1 < len(argv):
            i += 1
            val = argv[i].lower()
            if val not in VALID_PLANS:
                print(
                    f"Error: --plan must be one of: {', '.join(VALID_PLANS)}. Got: {val}",
                    file=sys.stderr,
                )
                _print_usage()
                sys.exit(2)
            args["plan"] = val
        elif a == "--check" and i + 1 < len(argv):
            i += 1
            feat = argv[i].lower()
            if feat not in FEATURE_ALIASES:
                known = ", ".join(sorted(set(FEATURE_ALIASES.keys())))
                print(
                    f"Error: unknown feature '{feat}'.\nKnown features: {known}",
                    file=sys.stderr,
                )
                sys.exit(2)
            args["check_feature"] = feat
        elif a.startswith("-"):
            print(f"Unknown flag: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        else:
            print(f"Unexpected argument: {a}", file=sys.stderr)
            _print_usage()
            sys.exit(2)
        i += 1

    return args


def _print_usage():
    print(
        "Usage: plan-capability-checker.py [--plan <free|pro|max5|max20|team|enterprise>]\n"
        "                                   [--json] [--suggest]\n"
        "                                   [--check <feature>]\n"
        "\n"
        "Features for --check:\n"
        "  auto-mode, code-review, cloud-scheduled-tasks, cloud-auto-fix,\n"
        "  agent-teams, context-1m, remote-control, desktop-scheduled-tasks, batch",
        file=sys.stderr,
    )


# ---------------------------------------------------------------------------
# 진입점
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])

    plan, detected_method = resolve_plan(args["plan"])

    features = check_features(plan, args["check_feature"])
    if args["check_feature"] and not features:
        print(
            f"Error: feature '{args['check_feature']}' not recognized.",
            file=sys.stderr,
        )
        sys.exit(2)

    result = build_result(plan, detected_method, features, args["suggest"])

    if args["json_output"]:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(format_text(result))


if __name__ == "__main__":
    main()
