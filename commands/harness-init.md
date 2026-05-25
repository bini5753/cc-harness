---
name: harness-init
description: 프로젝트 하네스를 자동 구성합니다. 프로파일링 → 환경 생성 → 프리플라이트 체크.
---

# /harness init

프로젝트 하네스를 프로파일링하고 환경을 자동 구성한다. 전체 흐름을 아래 단계 순서대로 실행하라.

## 인자 파싱

- **첫 번째 인자** (필수): `"프로젝트 설명"` — 사용자가 프로젝트를 한 줄로 설명한 텍스트. 없으면 사용자에게 요청하라.
- `--dry-run` (선택): 파일을 생성하지 않고 미리보기만 출력한다.
- `--plan PLAN` (선택): 사용자 플랜을 명시한다 (`pro`, `max`, `team`, `enterprise`). 생략 시 `max`로 가정한다.

현재 작업 디렉토리를 `TARGET_DIR`로 사용한다.

---

## Step 1: 의존성 체크

`core/registry.sh`를 source하여 `check_dependencies` 함수를 실행하라.

```sh
. "$HARNESS_DIR/core/registry.sh"
check_dependencies
```

jq 또는 python3가 없으면 설치 안내를 출력하고 중단한다.

## Step 2: 레지스트리 초기화

`registry_exists`를 호출하여 `~/.claude/harness-registry/`가 존재하는지 확인한다.
없으면 `registry_init`을 실행하여 초기화한다.

```sh
registry_exists || registry_init
```

## Step 3: 프로젝트 프로파일링

`core/profiler.sh`를 실행하여 프로파일 JSON을 생성한다.

```sh
PROFILE_JSON=$("$HARNESS_DIR/core/profiler.sh" "프로젝트 설명" "$TARGET_DIR")
```

**에러 처리**: profiler가 실패하면 (`exit code != 0` 또는 빈 출력), 최소 프로파일을 수동 구성한다:
- `project_type`을 `"hybrid"`로 설정
- `complexity`를 `"medium"`으로 설정
- 사용자에게 프로파일러 실패를 알리고, 기본값으로 계속 진행하겠다고 안내

`--plan` 인자가 있으면 프로파일의 `plan_capabilities`를 해당 플랜 기준으로 설정한다:
- `team` → `auto_mode: true`, `code_review: true`, `cloud_tasks: true`, `agent_teams: true`
- `enterprise` → 위와 동일 + `sso: true`
- `max`/`pro` → `auto_mode: false`, `code_review: false`, `cloud_tasks: true`, `agent_teams: false`

## Step 4: 프로파일 저장

`core/profiler-utils.py save`를 실행하여 프로파일을 레지스트리에 저장한다.

```sh
python3 "$HARNESS_DIR/core/profiler-utils.py" save \
  --registry-dir "$HOME/.claude/harness-registry" \
  --profile-json "$PROFILE_JSON"
```

유사 프로파일이 있으면 `match` 명령으로 확인하고, 이전에 성공한 유사 프로젝트 설정을 참조 가능하다고 사용자에게 안내한다.

## Step 5: 생성할 컴포넌트 목록 결정

프로파일 결과를 기반으로 아래 14개 컴포넌트 중 생성 대상을 결정한다.

| # | 컴포넌트 | 생성기 | 조건 |
|---|---------|--------|------|
| A | CLAUDE.md | `bootstrapper/generate-claude-md.md` | 항상 (기존 있으면 보강 모드) |
| B | .claude/rules/*.md | `bootstrapper/generate-rules.md` | 항상 |
| C | 훅 (.claude/hooks/) | `bootstrapper/generate-hooks.md` | 항상 |
| D | 커맨드 (.claude/commands/) | `bootstrapper/generate-commands.md` | 항상 |
| E | 에이전트 (.claude/agents/) | `bootstrapper/generate-agents.md` | complexity == "high" AND 2+ 전문 영역 |
| F | MCP/CLI 추천 | `bootstrapper/recommend-tools.md` | 항상 (추천만, 자동 설치 금지) |
| G | 퍼미션 프로파일 | `bootstrapper/generate-permissions.md` | 항상 |
| H | 가드레일 규칙 | `bootstrapper/generate-guardrails.md` | 항상 |
| I | 세션 브릿지 | `bootstrapper/generate-session-bridge.md` | 항상 |
| J | 병렬 실행 구성 | `bootstrapper/generate-parallel.md` | complexity == "high" AND plan_capabilities.agent_teams |
| K | 비용 관리 프로파일 | `bootstrapper/generate-cost-profile.md` | 항상 |
| L | Auto Mode 프로파일 | `bootstrapper/generate-auto-mode.md` | plan_capabilities.auto_mode == true |
| M | 스케줄링 프로파일 | `bootstrapper/generate-schedule.md` | 항상 |
| N | MCP/CLI 추천 목록 | (F와 통합) | — |

기존 하네스가 있으면 (`existing_harness.claude_md == true`), 덮어쓰기 대신 **병합 모드**로 전환한다.

## Step 6: 미리보기 출력

--dry-run 여부에 관계없이 먼저 미리보기를 출력한다. 아래 형식으로 표시:

```
╔══════════════════════════════════════════════╗
║  cc-harness init — 하네스 구성 미리보기      ║
╠══════════════════════════════════════════════╣
║  프로젝트: {project_id}                      ║
║  유형: {project_type}                        ║
║  스택: {language} / {framework} / {database}  ║
║  복잡도: {complexity}                        ║
║  플랜: {plan} (Auto Mode: {yes/no})          ║
╚══════════════════════════════════════════════╝

📂 생성될 파일:
  ✅ CLAUDE.md (초안 — 반드시 사람 검토 필요)
  ✅ .claude/rules/ (security.md, testing.md, ...)
  ✅ .claude/hooks/ (session-start.sh, post-compact-reinject.sh, ...)
  ✅ .claude/commands/ (status.md, review.md, test.md, ...)
  ✅ .claude/settings.json (hooks + permissions)
  ⬜ .claude/agents/ (complexity가 high가 아니므로 건너뜀)
  ✅ 가드레일 규칙 (레지스트리에 저장)
  ✅ 세션 브릿지 (SESSION-HANDOFF.md 템플릿)
  ⬜ Auto Mode (플랜 미지원으로 건너뜀)
  ...

📊 컨텍스트 예산 추정:
  CLAUDE.md: ~1,200 토큰 (1.2%)
  rules: ~800 토큰 (0.8%)
  MCP 스키마: ~3,000 토큰 (3.0%)
  커맨드 설명: ~500 토큰 (0.5%)
  합계: ~5,500 토큰 (5.5% of 100K)
  상태: ✅ 10% 한도 이내

💰 비용 추정:
  권장 모델: sonnet
  예상 일일 비용: ~$6.00
  Agent Teams: 비권장 (complexity != high)

🔧 MCP/CLI 추천:
  - github → gh CLI (이미 설치됨)
  - ...
```

## Step 7: --dry-run 분기

`--dry-run`이면 미리보기만 출력하고 종료한다. 다음 메시지를 출력:

> "🔍 Dry-run 완료. 실제 파일을 생성하려면 --dry-run 없이 다시 실행하세요."

`--dry-run`이 아니면 Step 8로 진행한다.

## Step 8: 사용자 승인 요청

미리보기를 보여준 후 사용자에게 승인을 요청한다:

> "위 구성으로 하네스를 생성하시겠습니까? (CLAUDE.md는 초안이며, 생성 후 반드시 검토해주세요)"

사용자가 거부하면 중단한다. 승인하면 Step 9로 진행한다.

## Step 9: 컴포넌트 순차 생성

승인 후, 아래 순서대로 각 생성기의 지침을 따라 컴포넌트를 생성한다. 각 생성기 `.md` 파일의 지침을 읽고 그대로 실행하라.

**생성 순서** (의존성 순서):

1. **CLAUDE.md** — `bootstrapper/generate-claude-md.md`의 지침에 따라 생성.
   - 60줄 골든룰 적용. 7개 섹션.
   - 기존 CLAUDE.md가 있으면 기존 내용을 보존하며 보강.
   - 생성 후 반드시 사용자에게 내용을 보여주고 **검토/수정 기회**를 제공한다.
   - 사용자 승인 없이 CLAUDE.md를 최종 적용하지 마라.

2. **.claude/rules/** — `bootstrapper/generate-rules.md`의 지침에 따라 생성.
   - CLAUDE.md에서 넘친 도메인 규칙을 분리.
   - 파일당 50줄 제한.

3. **훅 + settings.json** — `bootstrapper/generate-hooks.md`의 지침에 따라 생성.
   - .claude/hooks/ 디렉토리에 쉘 스크립트 생성 + `chmod +x`.
   - .claude/settings.json에 hooks 키 병합 (기존 설정 보존).
   - Anti-Rationalization Gate (Stop 훅) 포함.
   - 공통 훅: SessionStart(startup/compact), PreCompact, PostCompact, Stop, PreToolUse(Bash), PostToolUse(Read), PermissionDenied, TaskCreated.

4. **커맨드** — `bootstrapper/generate-commands.md`의 지침에 따라 생성.
   - 공통: /status, /review, /test, /catchup, /compact-guide, /cost-check.
   - 유형별 추가 커맨드.
   - 프로젝트당 최대 10개.

5. **에이전트** — `bootstrapper/generate-agents.md`의 지침에 따라 생성.
   - complexity == "high" AND 2+ 전문 영역일 때만 생성.
   - memory, isolation, effort, color 필드 포함.
   - model 필드 명시.

6. **MCP/CLI 추천** — `bootstrapper/recommend-tools.md`의 지침에 따라 추천 목록 출력.
   - CLI 우선 원칙 (profiles/mcp-cli-map.json 참조).
   - Computer Use는 최후 수단.
   - 자동 설치하지 않고 추천만 한다.

7. **퍼미션 프로파일** — `bootstrapper/generate-permissions.md`의 지침에 따라 생성.
   - .claude/settings.json의 permissions 섹션.
   - Auto Mode가 가능하면 .claude/settings.local.json에 Auto Mode 프리셋 생성.

8. **가드레일 규칙** — `bootstrapper/generate-guardrails.md`의 지침에 따라 생성.
   - 레지스트리의 guardrails/ 디렉토리에 저장.
   - 글로벌 R01-R07은 이미 존재하므로 중복 생성하지 않음.

9. **세션 브릿지** — `bootstrapper/generate-session-bridge.md`의 지침에 따라 생성.
   - SESSION-HANDOFF.md 템플릿.
   - watchPaths 설정.
   - auto-memory와의 역할 분리 준수.

10. **병렬 실행 구성** — `bootstrapper/generate-parallel.md`의 지침에 따라 생성.
    - Agent Teams는 Opus 4.6 접근이 확인된 경우에만.
    - 조건 미충족 시 건너뛰고 사유 출력.

11. **비용 관리 프로파일** — `bootstrapper/generate-cost-profile.md`의 지침에 따라 생성.

12. **Auto Mode 프로파일** — `bootstrapper/generate-auto-mode.md`의 지침에 따라 생성.
    - plan_capabilities.auto_mode == false이면 건너뛰고 acceptEdits 폴백 안내.
    - 반드시 .claude/settings.local.json에 생성 (공유 settings.json 금지).

13. **스케줄링 프로파일** — `bootstrapper/generate-schedule.md`의 지침에 따라 생성.
    - /loop 최소 간격 5분 제한.

## Step 10: 컨텍스트 예산 검증

모든 컴포넌트 생성 후, `core/context-budget.py`를 실행하여 실제 컨텍스트 예산을 계산한다.

```sh
python3 "$HARNESS_DIR/core/context-budget.py" \
  --context-window 100000 \
  --claude-md-tokens {실제 CLAUDE.md 토큰 수} \
  --rules-tokens {실제 rules 총 토큰 수} \
  --mcp-tokens {추정 MCP 토큰 수} \
  --skill-desc-tokens 0 \
  --command-desc-tokens {커맨드 설명 토큰 수}
```

경고(violations)가 있으면 사용자에게 알리고 해당 컴포넌트 축소를 권고한다.

## Step 11: 최종 요약 출력

```
╔══════════════════════════════════════════════╗
║  cc-harness init 완료                        ║
╠══════════════════════════════════════════════╣
║  생성된 파일: {N}개                           ║
║  CLAUDE.md: ✅ (검토 완료)                    ║
║  훅: {N}개                                   ║
║  커맨드: {N}개                               ║
║  규칙 파일: {N}개                            ║
║  컨텍스트 사용: {X}% (한도: 10%)              ║
╚══════════════════════════════════════════════╝
```

## Step 12: ai-project-system 트리거

하네스 구성 완료 후, 사용자에게 ai-project-system 프로젝트 계획 생성을 제안한다:

> "하네스 구성이 완료되었습니다. 프로젝트 계획 수립을 위해 ai-project-system을 실행하시겠습니까?"
>
> "추천: 다음 명령어로 프로젝트 계획서를 생성하세요:"
> ```
> /ai-project-system init
> ```

ai-project-system이 설치되어 있지 않으면:

> "ai-project-system 스킬이 감지되지 않았습니다. 프로젝트 관리가 필요하면 설치를 권장합니다."

---

## 에러 처리 요약

| 상황 | 처리 |
|------|------|
| jq/python3 미설치 | 설치 안내 출력 + 중단 |
| profiler 실패 | project_type="hybrid", complexity="medium" 폴백 |
| 템플릿 파일 없음 | 빈 병합 결과 사용 + 경고 |
| 기존 CLAUDE.md 있음 | 보강 모드 (기존 내용 보존) |
| 기존 settings.json 있음 | hooks/permissions 키만 병합 |
| 사용자 승인 거부 | 즉시 중단, 파일 미생성 |
| 컨텍스트 예산 초과 | 경고 + 축소 권고 (생성은 완료) |

## 주의사항

- CLAUDE.md는 **절대** 사용자 검토 없이 최종 적용하지 마라.
- 기존 사용자 수정 내용은 **절대** 덮어쓰지 마라.
- Auto Mode 설정은 반드시 `.claude/settings.local.json`에 생성하라 (공유 settings.json 금지).
- 각 생성기 `.md`의 지침을 정확히 따르라. 이 파일은 오케스트레이션만 담당한다.
- `--dry-run` 시 어떤 파일도 생성/수정하지 마라.
