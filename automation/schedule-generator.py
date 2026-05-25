#!/usr/bin/env python3
"""
automation/schedule-generator.py — /loop 프리셋 및 Desktop Scheduled Tasks 설정 생성기.

프로젝트 유형에 따라 최적의 스케줄링 프리셋을 생성한다:
  - /loop 프리셋: 세션 범위 반복 작업 (최소 5분 간격)
  - Desktop Scheduled Tasks: 앱 실행 중 로컬 스케줄 (cron 형식)

Cloud Scheduled Tasks는 Phase 10.5에서 별도 처리됨.

Usage:
    python3 automation/schedule-generator.py --project-type api-backend [--json] [--type loop|desktop|all]
    python3 automation/schedule-generator.py --profile <json_file> [--json] [--type loop|desktop|all]

Exit codes:
    0 = success
    1 = error
    2 = usage error
"""

import json
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# 상수
# ---------------------------------------------------------------------------

MIN_LOOP_INTERVAL_MINUTES = 5  # /loop 최소 간격

# 모델별 토큰 단가 (USD per 1M output tokens, Sonnet 기준)
# Phase 10 기준: 비용 추정을 위한 근사값
MODEL_PRICE_PER_1M_OUTPUT = 15.0   # claude-sonnet ($/1M output tokens)
MODEL_PRICE_PER_1M_INPUT  =  3.0   # claude-sonnet ($/1M input tokens)
# 평균 입/출력 비율 가정: run당 토큰의 60%가 입력, 40%가 출력
INPUT_RATIO  = 0.60
OUTPUT_RATIO = 0.40

MINUTES_PER_DAY = 60 * 24

# ---------------------------------------------------------------------------
# 프리셋 정의
# ---------------------------------------------------------------------------

# 각 항목:
#   loop_name:          /loop 프리셋 식별자
#   loop_label:         /loop 커맨드 레이블 (Korean)
#   interval_minutes:   간격 (분)
#   description:        용도 설명 (Korean)
#   estimated_tokens:   run당 예상 토큰 수
#   desktop_tasks:      Desktop Scheduled Tasks 목록 (list of dict)
#     name / schedule (cron) / prompt

PRESETS: dict[str, dict] = {
    "data-pipeline-realtime": {
        "loop_name": "api-health-check",
        "loop_label": "API 상태 체크",
        "interval_minutes": 10,
        "description": "API 엔드포인트 상태 확인",
        "estimated_tokens_per_run": 5000,
        "desktop_tasks": [
            {
                "name": "daily-pipeline-audit",
                "schedule": "0 2 * * *",
                "prompt": "파이프라인 전체 상태 감사: 지연/오류/처리량 분석 후 보고서 생성",
            },
            {
                "name": "weekly-throughput-report",
                "schedule": "0 9 * * 1",
                "prompt": "주간 데이터 처리량 리포트 생성 + 병목 지점 분석",
            },
        ],
    },

    "automation-bot": {
        "loop_name": "schedule-status-check",
        "loop_label": "스케줄 상태 확인",
        "interval_minutes": 30,
        "description": "예약된 태스크 실행 상태 확인",
        "estimated_tokens_per_run": 3000,
        "desktop_tasks": [
            {
                "name": "daily-bot-health",
                "schedule": "0 8 * * *",
                "prompt": "봇 일일 헬스체크: 어제 실행 결과 요약 + 실패 원인 분석",
            },
            {
                "name": "hourly-queue-monitor",
                "schedule": "0 * * * *",
                "prompt": "작업 큐 상태 확인 + 적체 감지 시 알림",
            },
        ],
    },

    "web-frontend": {
        "loop_name": "build-status-check",
        "loop_label": "빌드 상태 확인",
        "interval_minutes": 15,
        "description": "빌드/테스트 상태 모니터링",
        "estimated_tokens_per_run": 4000,
        "desktop_tasks": [
            {
                "name": "daily-audit",
                "schedule": "0 2 * * *",
                "prompt": "npm audit 실행 + 취약점 보고서 생성",
            },
            {
                "name": "weekly-bundle-analysis",
                "schedule": "0 10 * * 1",
                "prompt": "번들 크기 분석 + 성능 회귀 탐지 보고서",
            },
        ],
    },

    "api-backend": {
        "loop_name": "server-health-check",
        "loop_label": "서버 상태 확인",
        "interval_minutes": 10,
        "description": "서버 헬스 및 응답 지연 모니터링",
        "estimated_tokens_per_run": 5000,
        "desktop_tasks": [
            {
                "name": "daily-audit",
                "schedule": "0 2 * * *",
                "prompt": "npm audit 실행 + 취약점 보고서 생성",
            },
            {
                "name": "daily-log-analysis",
                "schedule": "0 6 * * *",
                "prompt": "전날 에러 로그 집계 + 이상 패턴 탐지 보고서",
            },
        ],
    },

    "ml-service": {
        "loop_name": "training-progress-check",
        "loop_label": "학습 진행 확인",
        "interval_minutes": 30,
        "description": "모델 학습 진행 상황 및 메트릭 모니터링",
        "estimated_tokens_per_run": 6000,
        "desktop_tasks": [
            {
                "name": "daily-experiment-summary",
                "schedule": "0 22 * * *",
                "prompt": "오늘 실행된 실험 결과 요약 + 최우수 모델 후보 선정",
            },
            {
                "name": "weekly-model-eval",
                "schedule": "0 9 * * 0",
                "prompt": "주간 모델 평가: 기준선 대비 성능 비교 보고서 생성",
            },
        ],
    },

    "content-agent": {
        "loop_name": "content-update-check",
        "loop_label": "컨텐츠 업데이트",
        "interval_minutes": 60,
        "description": "컨텐츠 갱신 및 게시 상태 확인",
        "estimated_tokens_per_run": 8000,
        "desktop_tasks": [
            {
                "name": "daily-content-refresh",
                "schedule": "0 7 * * *",
                "prompt": "오늘의 컨텐츠 파이프라인 실행 + 품질 검토 후 게시 대기열 업데이트",
            },
            {
                "name": "weekly-engagement-report",
                "schedule": "0 10 * * 1",
                "prompt": "주간 컨텐츠 성과 분석 + 다음 주 주제 추천",
            },
        ],
    },
}

ALL_PROJECT_TYPES = list(PRESETS.keys()) + ["generic"]

# ---------------------------------------------------------------------------
# 비용 추정
# ---------------------------------------------------------------------------


def estimate_daily_cost_usd(tokens_per_run: int, interval_minutes: int) -> float:
    """
    하루 동안의 예상 비용을 USD로 추정한다.

    runs_per_day = MINUTES_PER_DAY / interval_minutes
    cost = runs_per_day * tokens_per_run * (input_ratio * input_price + output_ratio * output_price) / 1_000_000
    """
    if interval_minutes <= 0:
        return 0.0
    runs_per_day = MINUTES_PER_DAY / interval_minutes
    blended_price = (
        INPUT_RATIO  * MODEL_PRICE_PER_1M_INPUT +
        OUTPUT_RATIO * MODEL_PRICE_PER_1M_OUTPUT
    )
    cost = runs_per_day * tokens_per_run * blended_price / 1_000_000
    return round(cost, 2)


# ---------------------------------------------------------------------------
# 스케줄링 의사결정 트리
# ---------------------------------------------------------------------------

SCHEDULING_DECISION_TREE = """스케줄링 방식 선택 가이드
==========================

[질문 1] 세션 범위 내 반복 작업인가?
  YES → /loop 사용
    - 세션이 끊기면 중지됨
    - 최소 간격: 5분
    - 예시: /loop 10m "API 상태 체크"

  NO → [질문 2]로 진행

[질문 2] Claude Code 앱이 실행 중인 동안만 동작해도 되는가?
  YES → Desktop Scheduled Tasks 사용
    - cron 형식 지원
    - 앱이 꺼지면 중지됨
    - 예시: 매일 새벽 2시 감사 실행

  NO → [질문 3]으로 진행

[질문 3] 앱 비활성 상태에서도 실행 필요한가? (Cloud Tasks)
  YES → Cloud Scheduled Tasks 사용 (Phase 10.5)
    - 클라우드 인프라에서 실행
    - claude.ai 계정 연동 필요
    - 프롬프트 자기완결성 필수
    - 외부 자격증명 필요 시 별도 처리

요약 비교표
-----------
방식                    | 세션 의존 | 앱 의존 | 클라우드 필요
/loop                  |    YES    |   YES   |     NO
Desktop Scheduled      |     NO    |   YES   |     NO
Cloud Scheduled Tasks  |     NO    |    NO   |    YES
"""

# ---------------------------------------------------------------------------
# 프리셋 빌드
# ---------------------------------------------------------------------------


def build_loop_preset(project_type: str, preset: dict) -> dict:
    """단일 /loop 프리셋 dict를 생성한다."""
    tokens = preset["estimated_tokens_per_run"]
    interval = preset["interval_minutes"]
    return {
        "name": preset["loop_name"],
        "loop_command": f'/loop {interval}m "{preset["loop_label"]}"',
        "interval_minutes": interval,
        "description": preset["description"],
        "estimated_tokens_per_run": tokens,
        "estimated_daily_cost_usd": estimate_daily_cost_usd(tokens, interval),
        "type": "loop",
    }


def build_desktop_tasks(preset: dict) -> list[dict]:
    """Desktop Scheduled Tasks 목록을 생성한다."""
    result = []
    for task in preset.get("desktop_tasks", []):
        result.append({
            "name": task["name"],
            "schedule": task["schedule"],
            "prompt": task["prompt"],
            "type": "desktop",
        })
    return result


def generate_schedule_config(project_type: str) -> dict:
    """프로젝트 유형에 맞는 스케줄 설정 전체를 생성한다."""
    preset = PRESETS.get(project_type)
    if preset is None:
        # 제네릭 폴백 — 안전한 최소 기본값
        preset = {
            "loop_name": "status-check",
            "loop_label": "상태 확인",
            "interval_minutes": 30,
            "description": f"{project_type} 상태 모니터링",
            "estimated_tokens_per_run": 3000,
            "desktop_tasks": [
                {
                    "name": "daily-audit",
                    "schedule": "0 2 * * *",
                    "prompt": "프로젝트 일일 감사 실행 + 이상 탐지 보고",
                },
            ],
        }

    loop_preset = build_loop_preset(project_type, preset)
    desktop_tasks = build_desktop_tasks(preset)

    # /loop 최소 간격 경고
    warnings: list[str] = []
    if preset["interval_minutes"] < MIN_LOOP_INTERVAL_MINUTES:
        warnings.append(
            f"/loop 간격 {preset['interval_minutes']}분은 최소 간격 "
            f"{MIN_LOOP_INTERVAL_MINUTES}분보다 짧습니다. "
            f"{MIN_LOOP_INTERVAL_MINUTES}분 이상으로 조정하세요."
        )

    return {
        "project_type": project_type,
        "presets": [loop_preset],
        "desktop_tasks": desktop_tasks,
        "scheduling_decision_tree": SCHEDULING_DECISION_TREE.strip(),
        "warnings": warnings,
        "_note": (
            "/loop는 세션 범위 내 반복 작업용입니다. "
            "최소 간격 5분. "
            "Desktop Scheduled Tasks는 앱이 실행 중일 때만 동작합니다. "
            "Cloud Scheduled Tasks는 Phase 10.5에서 별도 처리됩니다."
        ),
    }


# ---------------------------------------------------------------------------
# 인수 파싱
# ---------------------------------------------------------------------------


def parse_args(argv: list[str]) -> dict:
    """커맨드라인 인수를 파싱한다 (argparse 미사용, 기존 스타일 유지)."""
    args = {
        "project_type": "",
        "profile_file": "",
        "json_output": False,
        "filter_type": "all",   # loop | desktop | all
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            args["json_output"] = True
        elif a == "--project-type" and i + 1 < len(argv):
            i += 1
            args["project_type"] = argv[i]
        elif a == "--profile" and i + 1 < len(argv):
            i += 1
            args["profile_file"] = argv[i]
        elif a == "--type" and i + 1 < len(argv):
            i += 1
            val = argv[i].lower()
            if val not in ("loop", "desktop", "all"):
                print(f"Error: --type must be loop, desktop, or all. Got: {val}", file=sys.stderr)
                _print_usage()
                sys.exit(2)
            args["filter_type"] = val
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
        "Usage: schedule-generator.py (--project-type <type> | --profile <json_file>)\n"
        "                             [--json] [--type loop|desktop|all]\n"
        "\n"
        f"Project types: {', '.join(ALL_PROJECT_TYPES)}",
        file=sys.stderr,
    )


# ---------------------------------------------------------------------------
# 프로파일 파일 로딩
# ---------------------------------------------------------------------------


def load_profile_file(path: str) -> dict:
    """JSON 프로파일 파일을 읽어 dict를 반환한다."""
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
    """프로파일 dict에서 project_type을 추출한다."""
    return profile.get("project_type", "generic")


# ---------------------------------------------------------------------------
# 출력 포맷
# ---------------------------------------------------------------------------


def apply_filter(config: dict, filter_type: str) -> dict:
    """
    filter_type에 따라 presets / desktop_tasks를 필터링한다.
    원본 config를 변경하지 않고 복사본을 반환한다.
    """
    result = dict(config)
    if filter_type == "loop":
        result["desktop_tasks"] = []
    elif filter_type == "desktop":
        result["presets"] = []
    # "all"이면 그대로
    return result


def format_text(config: dict) -> str:
    """스케줄 설정을 사람이 읽기 좋은 텍스트로 포맷한다."""
    lines = []
    pt = config["project_type"]

    lines.append(f"=== 스케줄 설정 생성: {pt} ===")
    lines.append("")

    # 경고
    for w in config.get("warnings", []):
        lines.append(f"[경고] {w}")
    if config.get("warnings"):
        lines.append("")

    # /loop 프리셋
    presets = config.get("presets", [])
    if presets:
        lines.append(f"[/loop 프리셋 ({len(presets)}개)]")
        for p in presets:
            lines.append(f"  이름:         {p['name']}")
            lines.append(f"  커맨드:       {p['loop_command']}")
            lines.append(f"  간격:         {p['interval_minutes']}분")
            lines.append(f"  설명:         {p['description']}")
            lines.append(f"  예상 토큰/회: {p['estimated_tokens_per_run']:,}")
            lines.append(f"  예상 일비용:  ${p['estimated_daily_cost_usd']:.2f} USD")
            lines.append("")
    else:
        lines.append("[/loop 프리셋] — 필터 적용으로 표시되지 않음")
        lines.append("")

    # Desktop Scheduled Tasks
    desktop = config.get("desktop_tasks", [])
    if desktop:
        lines.append(f"[Desktop Scheduled Tasks ({len(desktop)}개)]")
        for t in desktop:
            lines.append(f"  이름:   {t['name']}")
            lines.append(f"  스케줄: {t['schedule']}")
            lines.append(f"  프롬프트: {t['prompt']}")
            lines.append("")
    else:
        lines.append("[Desktop Scheduled Tasks] — 필터 적용으로 표시되지 않음")
        lines.append("")

    # 의사결정 트리
    lines.append("[스케줄링 의사결정 트리]")
    lines.append(config.get("scheduling_decision_tree", ""))
    lines.append("")

    # 안내
    lines.append(config.get("_note", ""))

    return "\n".join(lines)


# ---------------------------------------------------------------------------
# 진입점
# ---------------------------------------------------------------------------


def main():
    args = parse_args(sys.argv[1:])

    # 프로젝트 유형 결정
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

    # 설정 생성
    config = generate_schedule_config(project_type)

    # /loop 최소 간격 경고 출력 (--json 모드가 아닐 때)
    if not args["json_output"]:
        for w in config.get("warnings", []):
            print(f"Warning: {w}", file=sys.stderr)

    # 필터 적용
    filtered = apply_filter(config, args["filter_type"])

    # 출력
    if args["json_output"]:
        print(json.dumps(filtered, ensure_ascii=False, indent=2))
    else:
        print(format_text(filtered))


if __name__ == "__main__":
    main()
