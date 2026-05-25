## 3. 레이어 1: Bootstrapper (하네스 구성기)

### 커맨드: `/harness init`

모든 변경 커맨드에 `--dry-run` 플래그를 지원한다.
```bash
/harness init "주식 스크리닝 봇" --dry-run
# → 실제 파일 생성 없이 "이렇게 구성하겠습니다" + 컨텍스트 예산 + 비용 예측 미리보기 출력
```

#### 3-1. 프로젝트 프로파일러

사용자 입력 + 디렉토리 분석으로 프로젝트를 자동 분류한다.

**입력 소스 (우선순위 순):**
1. 사용자의 한 줄 설명 (필수)
2. 기존 디렉토리의 파일 구조 (있으면)
3. package.json / requirements.txt / pyproject.toml 등 (있으면)
4. 기존 CLAUDE.md (있으면 → 보강 모드로 전환)
5. 기존 .claude/ 디렉토리 (있으면 → 병합 모드로 전환)
6. Harness Registry의 유사 프로파일 매칭 — 이전에 성공한 유사 프로젝트 설정 자동 참조

**출력: 프로젝트 프로파일**
```json
{
  "project_id": "trading-bot-screener",
  "project_type": "data-pipeline-realtime",
  "categories": ["backend", "data", "automation", "ml"],
  "stack": {
    "language": "python",
    "framework": "fastapi",
    "database": "postgresql",
    "scheduler": "apscheduler",
    "external_apis": ["binance", "upbit"]
  },
  "patterns": ["cron-job", "websocket-stream", "incremental-learning"],
  "complexity": "high",
  "estimated_sessions": 10,
  "existing_harness": {
    "claude_md": true,
    "claude_md_lines": 45,
    "rules_files": 0,
    "hooks": 0,
    "commands": 0,
    "agents": 0,
    "mcp": ["github"],
    "plugins": []
  },
  "similar_profiles": ["trading-bot-futures@v2"],
  "inherited_from": "data-pipeline-realtime@base",
  "context_budget": {
    "estimated_claude_md_tokens": 1200,
    "estimated_mcp_tokens": 3000,
    "estimated_total_overhead_pct": 6.5,
    "context_window_size": "1M or 200K (plan-dependent)"
  },
  "cost_estimate": {
    "recommended_model": "sonnet",
    "estimated_daily_cost_usd": 6.0,
    "agent_teams_recommended": false,
    "batch_patterns": ["test-gen", "type-hint-migration"],
    "auto_mode_overhead_pct": 5
  },
  "parallel_strategy": {
    "parallelizable_modules": ["api", "strategy", "tests"],
    "recommended_pattern": "subagent",
    "agent_teams_threshold": "3+ independent modules with cross-review need",
    "background_agent_candidates": ["test-runner", "lint-checker"]
  },
  "permission_strategy": {
    "recommended_mode": "acceptEdits",
    "auto_mode_suitable": true,
    "auto_mode_soft_deny": ["프로덕션 API 직접 호출", "DB 스키마 변경"],
    "auto_mode_environment": "소프트웨어 개발. 트레이딩 봇. 프로덕션 API 접근 주의."
  },
  "scheduling": {
    "loop_presets": ["/loop 10m 'API 상태 체크 + 에러 스캔'"],
    "scheduled_tasks_candidates": ["매일 2AM: pytest 전체 실행"]
  },
  "agent_memory_config": {
    "code-reviewer": "project",
    "data-engineer": "project",
    "file-explorer": "local"
  },
  "plan_capabilities": {
    "detected_plan": "team",
    "auto_mode_available": true,
    "code_review_available": true,
    "cloud_tasks_available": true
  },
  "cloud_automation": {
    "auto_fix_suitable": true,
    "cloud_tasks_candidates": [
      {"prompt": "의존성 보안 감사 + 취약점 PR 생성", "schedule": "daily 2AM"},
      {"prompt": "테스트 커버리지 보고서 생성", "schedule": "daily 11PM"}
    ],
    "github_action_recommended": true,
    "github_action_mode": "interactive+automation"
  }
}
```

**프로젝트 유형 분류 (유연하게 확장 가능):**

| 유형 코드 | 설명 | 대표 패턴 |
|-----------|------|-----------|
| `web-frontend` | 프론트엔드 웹 앱 | React, Next.js, SPA |
| `api-backend` | API 서버 | REST, GraphQL, 인증 |
| `data-pipeline` | 데이터 수집/처리 | 크롤링, ETL, 스케줄링 |
| `data-pipeline-realtime` | 실시간 데이터 | 웹소켓, 스트리밍, 시세 |
| `automation-bot` | 자동화 봇 | SNS 봇, 알림, 스케줄 발행 |
| `ml-service` | ML/AI 서비스 | 학습, 추론, 데이터 축적 |
| `cli-tool` | CLI 도구 | 유틸리티, 스크립트 |
| `fullstack` | 풀스택 앱 | 프론트+백엔드+DB |
| `content-agent` | 콘텐츠 관리 에이전트 | 생성, 편집, 배포 자동화 |
| `hybrid` | 복합형 | 위 유형의 조합 |


#### 3-2. 환경 생성기

프로파일 결과를 기반으로 **14가지** 하네스 컴포넌트를 생성한다. [v5.1: 12→14 확장]

**템플릿 상속 체인:**
```
base.json (모든 프로젝트 공통)
  └── data-pipeline-realtime.json (유형별 기본)
        └── trading-bot-futures.json (프로젝트 커스텀)
              └── user-override (사용자가 수동 수정한 부분 — 병합 시 보존)
```
상위 템플릿의 설정을 하위가 오버라이드하되, 사용자가 수동 수정한 부분은 절대 덮어쓰지 않는다.

**중요 원칙: CLAUDE.md는 반드시 사람이 검토/승인해야 한다.**
cc-harness가 초안을 생성하되, "이 내용이 맞습니까?" 확인 후에만 적용한다.
에이전트가 CLAUDE.md를 직접 수정하는 것은 금지한다 (ETH Zurich 연구 근거).


**컴포넌트 A: CLAUDE.md**

(v4 내용 그대로 유지 — 60줄 골든룰, 3단계 분리 원칙, `<important if>` 태그, settings.json 우선)


**컴포넌트 B: 훅 (Hooks)** [v5: 25+ 이벤트 + 신규 필드]

.claude/settings.json에 프로젝트 유형별 훅 세트를 구성한다.

**훅 핸들러 유형 (4가지):**
| 핸들러 | 용도 | 예시 |
|--------|------|------|
| `command` | 쉘 스크립트 실행 (기본) | 포맷터, 린터, 파일 체크 |
| `prompt` | LLM에게 의미론적 판단 위임 | "이 편집이 인증 로직을 건드리는가?" |
| `agent` | 서브에이전트를 핸들러로 사용 | 복잡한 보안 리뷰 |
| `http` | 외부 서비스 웹훅 연동 | Slack 알림, CI 트리거 |

**[v5] 정확한 훅 이벤트 전체 목록 (2026년 4월 기준):**

| 이벤트 | 매처 | 지원 핸들러 | exit 2 동작 | 설명 |
|--------|------|-----------|------------|------|
| SessionStart | startup/resume/clear/compact | command만 | N/A | 세션 시작/재개/컴팩션 후 |
| UserPromptSubmit | (없음) | command, prompt | 프롬프트 수정/차단 | 사용자 입력 직전 가로채기 |
| PreToolUse | 도구명 regex | 전체 | **차단 가능** | 도구 실행 전 게이트 |
| PostToolUse | 도구명 regex | 전체 | N/A | 도구 실행 후 처리 |
| PostToolUseFailure | 도구명 regex | command | N/A | 도구 실행 실패 시 |
| PermissionRequest | 도구명 regex | command | 승인/거부 | 권한 프롬프트 시 |
| **PermissionDenied [v5]** | **(없음)** | **command** | **{retry:true} 시 재시도** | **Auto Mode 분류기 거부 후** |
| Notification | permissionprompt/compact 등 | command | N/A | 시스템 알림 |
| Stop | (없음) | 전체 | **작업 계속** (주의: 무한루프 위험) | Claude 응답 완료 시 |
| **StopFailure [v5]** | **(없음)** | **command** | **N/A** | **Stop 처리 실패 시** |
| PreCompact | (없음) | command | N/A | 컴팩션 직전 |
| **PostCompact [v5]** | **(없음)** | **command** | **N/A** | **컴팩션 완료 후** |
| SessionEnd | (없음) | command | N/A | 세션 종료 시 |
| SubagentStart | (없음) | command | N/A | 서브에이전트 시작 시 |
| SubagentStop | (없음) | command | N/A | 서브에이전트 종료 시 |
| **TaskCreated [v5]** | **(없음)** | **command** | **차단 가능** | **태스크(서브에이전트) 생성 시** |
| WorktreeCreate | (없음) | command | N/A | Agent Teams 워크트리 생성 |
| WorktreeRemove | (없음) | command | N/A | 워크트리 제거 |
| InstructionsLoaded | (없음) | command | N/A | 규칙 파일 로드 시 |
| ConfigChange | (없음) | command | N/A | 설정 변경 감지 |
| TeammateIdle | (없음) | command | N/A | Agent Teams 팀메이트 유휴 |
| TaskCompleted | (없음) | command | N/A | Agent Teams 태스크 완료 |
| Elicitation | (없음) | command | N/A | 사용자에게 질문 시 |
| ElicitationResult | (없음) | command | N/A | 사용자 응답 수신 시 |
| RulesFileLoad | (없음) | command | N/A | 규칙 파일 로드 감사 |

**[v5] 신규 훅 JSON 응답 필드:**

| 필드 | 이벤트 | 용도 |
|------|--------|------|
| `updatedInput` | PreToolUse | 도구 입력을 수정하여 전달 (예: git push → git push --dry-run) |
| `permissionDecision: "defer"` | PreToolUse | 헤드리스 세션에서 도구 호출 일시 중지 → --resume으로 재평가 |
| `watchPaths` | SessionStart | 파일 변경 자동 감지 (package.json, .env 등) |
| `last_assistant_message` | Stop/SubagentStop | Claude 마지막 응답 텍스트 (Anti-Rationalization 분석용) |
| `statusMessage` | 모든 command 훅 | 훅 실행 중 사용자에게 표시할 메시지 |
| `async: true` | 모든 command 훅 | 비차단(백그라운드) 실행 |

**공통 훅 (모든 프로젝트):**

| 이벤트 | 핸들러 | 동작 |
|--------|--------|------|
| SessionStart(startup) | command | git status + SESSION-HANDOFF.md 로드 + PROGRESS.md 다음 태스크 + **watchPaths 설정** |
| SessionStart(compact) | command | **Post-Compaction 규칙 재주입** — 핵심 규칙 + 현재 태스크 + 수정 파일 목록 |
| PreCompact | command | 현재 작업 상태 파일로 저장 (컴팩션 후 로드용) |
| **PostCompact [v5]** | command | **컴팩션 후 상태 검증 — PreCompact 저장 데이터와 비교** |
| PostToolUse(Write\|Edit\|**MultiEdit**) | command | 언어별 포맷터 자동 실행 (**[v5] MultiEdit 매처 추가**) |
| Stop | command | 변경 파일 로그 + git diff + SESSION-HANDOFF + 메트릭 + 비용 수집 |
| Stop | prompt | **Anti-Rationalization Gate** — 조기 완료 패턴 감지. **stop_hook_active + last_assistant_message 활용** |
| PreToolUse(Bash) | command | `rm -rf`, `drop table`, `truncate` 등 위험 명령어 차단 |
| PostToolUse(Read) | command | **프롬프트 인젝션 패턴 스캔** (의심 시 경고) |
| **PermissionDenied [v5]** | command | **Auto Mode 거부 패턴 로깅 → Learner 데이터** |
| **TaskCreated [v5]** | command | **서브에이전트 생성 게이트 — 비용 게이트와 연동, 동시 에이전트 수 제한** |

(유형별 추가 훅은 v4와 동일 + [v5] Auto Mode 관련 PermissionDenied 로깅)

**훅 타임아웃 설정 필수:**
| 핸들러 | 기본 타임아웃 | 권장 |
|--------|-------------|------|
| command | 600초 | 명시적 설정 권장 (의도 문서화) |
| prompt | 30초 | — |
| agent | 60초 | — |

**포맷터 훅 주의사항:**
자동 포맷팅 훅은 세션당 상당한 컨텍스트 토큰을 소모할 수 있다 (보고된 사례: 3라운드에 160K 토큰).
- `|| true` 추가 필수 — 포맷터 실패 시 Claude 전체 블로킹 방지
- **[v5] `async: true`로 비차단 실행 검토** — 느린 훅도 도구 호출을 지연시키지 않음
- 세션 간 수동 포맷팅도 검토

**[v5] MCP 도구 훅 매칭:**
MCP 도구에도 훅을 걸 수 있다. 매처 패턴: `mcp__서버명__도구명`
```json
{
  "PreToolUse": [{
    "matcher": "mcp__github__.*",
    "hooks": [{ "type": "command", "command": ".claude/hooks/github-guard.sh" }]
  }]
}
```

주의: 각 훅 스크립트는 .claude/hooks/ 에 저장하며, 실행 권한(chmod +x)을 자동 설정한다.
기존 settings.json이 있으면 hooks 키만 병합한다 (다른 설정 보존).
훅은 세션 시작 시 스냅샷되므로, 세션 중 설정 변경은 `/hooks` 메뉴에서 리뷰 후 적용된다.
**[v5] `disableAllHooks` 설정으로 모든 훅 일괄 비활성화 가능 (디버깅용)**


**컴포넌트 C: 커스텀 슬래시 커맨드** [v5: 커맨드 추가]

.claude/commands/ 에 프로젝트 유형별 명령어 .md 파일을 생성한다.

공통 커맨드:
- /status — 프로젝트 현재 상태 요약 (git, TODO, 최근 변경)
- /review — 최근 변경사항 코드 리뷰
- /test — 테스트 실행 + 결과 분석 + 실패 시 수정 제안
- /catchup — 세션 컨텍스트 복원
- /compact-guide — 현재 컨텍스트 사용률 확인 + 최적 컴팩션 시점 안내
- /plan — 비트리비얼 태스크 계획 모드 진입 (리서치-실행 분리)
- /cost-check — 현재 세션 비용 요약 + 최적화 팁
- **[v5 추가] /auto-mode-check** — Auto Mode 분류기 상태 확인 + 거부 이력 조회
- **[v5 추가] /schedule-check** — 현재 활성 /loop + Scheduled Tasks 상태 확인
- **[v5.1 추가] /plan-check** — 현재 플랜에서 사용 가능한 기능 확인 (Auto Mode, Code Review, Cloud Tasks 등)
- **[v5.1 추가] /cloud-tasks** — Cloud Scheduled Tasks 상태 확인 + 추천
- **[v5.1 추가] /ci-status** — claude-code-action 워크플로우 상태 + Auto-Fix PR 상태 확인

(유형별 추가 커맨드는 v4와 동일)

**안티패턴 방지:**
커맨드 수는 프로젝트당 최대 10개를 권장. **하루에 한 번 이상 하는 작업은 커맨드로, 나머지는 스킬로.**
**[v5] effort 프론트매터로 커맨드별 effort 레벨 설정 가능:**
```yaml
---
effort: low
---
프로젝트 상태를 빠르게 요약하세요...
```


**컴포넌트 D: 서브에이전트** [v5: memory/isolation/effort/color + Task() 제한]

complexity가 "high"이고, 서로 다른 전문성 영역이 2개 이상일 때만 생성.

.claude/agents/ 에 역할별 에이전트 .md 파일을 생성한다.

각 에이전트 파일에는 반드시 포함:
- 역할 정의, 담당 범위, 기술 스택, 작업 규칙
- 다른 에이전트와의 역할 경계 명시
- model 지정: 복잡한 추론 → `model: opus`, 일반 코딩 → `model: sonnet`, 탐색 → `model: haiku`
- tools 제한: 에이전트 역할에 필요한 도구만 허용 (allowedTools)
- **[v5] memory**: `user` (글로벌 기억), `project` (프로젝트 기억), `local` (세션 기억)
- **[v5] isolation**: `worktree` (독립 워크트리에서 실행)
- **[v5] effort**: `low`/`medium`/`high` (에이전트별 effort 레벨)
- **[v5] color**: `red`/`orange`/`yellow`/`green`/`blue`/`purple`/`pink`/`gray` (시각 구분)

**[v5] 리뷰어 에이전트 (확장):**
```yaml
---
name: code-reviewer
description: 코드 변경사항을 독립적으로 리뷰 (생성-평가 분리 원칙)
model: opus
tools: Read, Grep, Glob
memory: project
color: red
---
당신은 시니어 코드 리뷰어입니다.
작업 에이전트와 독립적으로, 변경사항의 품질/보안/아키텍처를 검토합니다.
구체적인 라인 참조와 수정 제안을 포함하세요.
이전 리뷰에서 발견한 반복 패턴을 기억하고 있습니다.
```

**[v5] 탐색 에이전트 (확장):**
```yaml
---
name: file-explorer
model: haiku
effort: low
isolation: worktree
color: blue
---
```

**[v5] Task(agent_type) 제한:**
에이전트가 생성할 수 있는 서브에이전트를 제한:
```yaml
---
name: team-lead
tools: Read, Write, Task(code-reviewer), Task(file-explorer)
---
```

**에이전트 설계 원칙:**
- 범용 에이전트(qa-agent) 대신 **특화 에이전트**(build-error-resolver)
- 서브에이전트는 **자체 컨텍스트**에서 실행 → 메인 컨텍스트 보호
- 서브에이전트 결과는 요약만 메인에 반환
- 서브에이전트는 다른 서브에이전트를 생성할 수 없다 (무한 중첩 방지) — **[v5] Task() 프론트매터로 세밀 제어 가능**
- 비용 최적화: 탐색→haiku, 리뷰→opus, 구현→sonnet
- **[v5] @ 멘션으로 서브에이전트 직접 호출 가능** (타입어헤드 자동완성)


**컴포넌트 E: MCP/CLI 추천** [v5: Computer Use 추가]

> "CLI 도구는 가장 컨텍스트 효율적인 외부 서비스 연동 방법이다."

**도구 선택 의사결정 트리:** [v5: 4단계로 확장]
```
1. Claude가 이미 잘 아는 CLI가 있는가?
   (gh, docker, psql, mysql, curl, jq, sentry-cli, aws cli 등)
   → YES → CLI 사용 권장
   → NO → 2번으로

2. 해당 기능이 MCP 서버로 존재하는가?
   → YES → 도구 수 10개 이하면 MCP 추천, 초과면 경량 CLI 래퍼
   → NO → 3번으로

3. 직접 API 호출이 가능한가?
   → YES → Bash + curl + jq
   → NO → 4번으로

4. [v5 추가] Computer Use로 해결 가능한가?
   → YES → Computer Use (최후 수단 — 느리고 비용 높음, 민감 앱 기본 차단)
   → NO → 불가능 안내
```

(MCP 예산 규칙, CLI 우선 매핑은 v4와 동일)

**[v5 추가] deniedMcpServers 설정:**
```json
{
  "deniedMcpServers": ["untrusted-server-name"]
}
```
보안 위험이 있는 MCP 서버를 명시적으로 차단.


**컴포넌트 F: 퍼미션 프로파일** [v5: Auto Mode 통합]

Claude Code 내장 권한 시스템과 연동하여, 프로젝트 유형별 적절한 퍼미션을 settings.json에 구성한다.

```json
// .claude/settings.json — permissions 섹션
{
  "permissions": {
    "allow": [
      "Read", "Glob", "Grep",
      "Write(src/**)", "Write(tests/**)",
      "Bash(npm test)", "Bash(npm run lint)"
    ],
    "deny": [
      "Bash(rm -rf *)", "Bash(git push --force)",
      "Write(.env*)", "Bash(curl * | bash)"
    ]
  }
}
```

**[v5] Auto Mode 퍼미션 프리셋:**
```json
// .claude/settings.local.json (개인 — 공유 불가)
{
  "autoMode": {
    "environment": "{{프로젝트 유형에 따라 자동 생성}}",
    "allow": ["{{유형별 안전 명령어}}"],
    "soft_deny": ["{{유형별 위험 명령어}}"]
  }
}
```

| 프로젝트 유형 | 기본 모드 | Auto Mode | 추가 soft_deny |
|-------------|----------|-----------|---------------|
| data-pipeline-realtime | acceptEdits | ⚠️ 주의 | 프로덕션 API, DB 직접 접근 |
| automation-bot | manual | ❌ 비권장 | 프로덕션 API, 배포 |
| web-frontend | **auto** | ✅ 적합 | — |
| ml-service | acceptEdits | ⚠️ 주의 | 학습 데이터, 모델 배포 |

**헤드리스 모드 퍼미션 프리셋:**
| 프리셋 | 용도 | allowedTools |
|--------|------|-------------|
| read-only | CI 분석 | Read, Grep, Glob |
| limited-write | 버그 수정 | Read, Write, Edit, Bash(test) |
| full | 자동 생성 | Read, Write, Edit, Bash(*) |
| **[v5] bare-read** | **최고속 분석** | **Read, Grep (--bare 모드용)** |


**컴포넌트 G: 가드레일 레지스트리** [v5: R06/R07 추가]

(v4 R01~R05 그대로 유지)

```json
{
  "id": "R06-auto-mode-config",
  "description": "[v5] Auto Mode 환경 설정 검증",
  "event": "SessionStart",
  "matcher": "startup",
  "condition": "auto mode enabled but environment not configured",
  "action": "warn",
  "handler": "command",
  "handler_path": "hooks/auto-mode-check.sh",
  "severity": "high"
},
{
  "id": "R07-loop-budget",
  "description": "[v5] /loop 비용 상한",
  "event": "PreToolUse",
  "matcher": ".*",
  "condition": "loop iteration cost exceeds threshold",
  "action": "warn",
  "handler": "command",
  "handler_path": "hooks/loop-budget.sh",
  "severity": "medium"
}
```


**컴포넌트 H: 세션 브릿지**

(v4 내용 그대로 유지 + [v5] auto-memory 역할 분리 반영)


**컴포넌트 I: Agent Teams 구성** [v5: 배경 에이전트 + 프론트매터 확장]

(v4 내용 그대로 유지 + [v5] 배경 에이전트 패턴, isolation: worktree, worktree.sparsePaths)


**컴포넌트 J: 비용 관리 프로파일** [v5: Auto Mode 오버헤드]

(v4 내용 그대로 유지 + [v5] Auto Mode 분류기 토큰 오버헤드, /usage 통합)


**컴포넌트 K: Auto Mode 프로파일** [v5 신규]

프로젝트 유형별 Auto Mode 환경/allow/soft_deny 규칙을 자동 생성:
- `claude auto-mode defaults` 기반으로 기본 규칙 참조
- 프로젝트 스택 분석 → 신뢰 인프라 자동 식별
- soft_deny에 프로젝트 유형별 위험 패턴 추가
- `claude auto-mode critique`로 생성된 규칙 검증

**생성 조건:**
- Auto Mode 적합 프로젝트에만 생성 (automation-bot 제외)
- 사용자 승인 후에만 적용


**컴포넌트 L: 스케줄링 프로파일** [v5 신규]

프로젝트 유형별 /loop 프리셋 및 Scheduled Tasks 추천:
- data-pipeline-realtime: `/loop 10m "API 상태 체크"`, 매일 백테스트 실행
- automation-bot: `/loop 30m "스케줄 상태"`, 주간 콘텐츠 분석
- web-frontend: `/loop 5m "빌드 상태"` (개발 중에만)


**컴포넌트 M: Cloud Automation 프로파일** [v5.1 신규]

프로젝트 유형별 Cloud Scheduled Tasks + Auto-Fix + CI/CD 설정:
- Cloud Tasks 프리셋: 프로젝트 유형별 추천 작업 + 스케줄 + 자기완결적 프롬프트 템플릿
- Auto-Fix 적합성: CI 파이프라인이 Auto-Fix에 적합한지 분석
- claude-code-action 워크플로우: Interactive+Automation 모드 YAML 자동 생성
- Code Review 설정: 플랜 가용성 확인 후 안내

**생성 조건:**
- Cloud Tasks: 모든 플랜에서 생성
- Auto-Fix: GitHub 레포가 연결된 프로젝트만
- claude-code-action: GitHub 사용 프로젝트만
- Code Review: Team/Enterprise 플랜만


**컴포넌트 N: Plan Capability 프로파일** [v5.1 신규]

플랜별 기능 가용성을 자동 감지하여 하네스 구성에 반영:
```json
{
  "detected_plan": "team",
  "capabilities": {
    "auto_mode": true,
    "code_review": true,
    "cloud_tasks": true,
    "cloud_auto_fix": true,
    "agent_teams": true,
    "computer_use": true,
    "remote_control": true,
    "scheduled_tasks_desktop": true,
    "extra_usage": true
  },
  "fallbacks": {
    "auto_mode": "acceptEdits",
    "code_review": "커스텀 code-reviewer 에이전트",
    "agent_teams": "서브에이전트 + 배경 에이전트"
  }
}
```

cc-harness의 모든 컴포넌트 생성기는 이 프로파일을 참조하여 미지원 기능을 우아하게 스킵한다.

**[v5.2 추가] 플랜 감지 방법 (우선순위 순):**
1. `/usage` 출력 파싱 → 플랜 유형/한도 정보 추출
2. Auto Mode 진입 시도 → "unavailable for your plan" 메시지 감지
3. 사용자 수동 입력 (`/harness init --plan team`)으로 폴백
4. 감지 결과는 `plan-capabilities/capability-map.json`에 캐시 (24시간 TTL)


#### 3-3. 프리플라이트 체커 [v5: 체크 항목 확장]

환경 구성 후 모든 것이 올바르게 작동하는지 검증한다.

체크 항목: [v5.1: 16→20]
1. CLAUDE.md — 필수 섹션 존재 + 프로젝트 설명과 실제 구조 일치
2. CLAUDE.md 크기 — 60줄 이하 ✅ / 60~150줄 ⚠️ / 150줄 초과 🔴 분리 필요
3. 훅 — settings.json 문법 오류 없음 + 훅 스크립트 존재 + 실행 권한 + 참조 도구 설치 여부
4. Post-Compaction 훅 존재 여부 — SessionStart(compact) 훅이 있는가
5. Stop 훅 안전성 — stop_hook_active 체크가 포함되어 있는가 (무한루프 방지)
6. 커맨드 — .md 파일 존재 + 내용 비어있지 않음
7. 에이전트 — 파일 구조 정합성 + 역할 중복 없음 + model 필드 + **[v5] memory/effort 필드**
8. 의존성 — 패키지 설치 여부 + .env 필수 변수 존재 여부 (값은 확인 안 함)
9. 템플릿 정합성 — 상속 체인 무결성 + 오버라이드 충돌 없음
10. 컨텍스트 예산 — 상시 점유 토큰이 전체의 10% 이내인가
11. 보안 검증 — 프롬프트 인젝션 스캔 훅 존재 + 퍼미션 deny 규칙 설정됨
12. 비용 설정 검증 — 서브에이전트 모델 지정됨 + 비용 게이트 존재
13. **[v5] Auto Mode 설정 검증** — auto mode 사용 시 environment 설정됨 + soft_deny 적절함
14. **[v5] PostCompact 훅 존재** — PreCompact만 있고 PostCompact가 없으면 경고
15. **[v5] PermissionDenied 로깅 훅 존재** — Auto Mode 사용 시 거부 패턴 추적 가능한가
16. 스냅샷 생성 — 프리플라이트 통과 시 자동 스냅샷 저장 (롤백용)
17. **[v5.1] Plan Capability 검증** — 현재 플랜에서 미지원 기능이 설정에 포함되어 있으면 경고
18. **[v5.1] Cloud Tasks 프롬프트 자기완결성** — 대화형 가정이 포함된 프롬프트 감지 시 경고
19. **[v5.1] claude-code-action 권한 최소화** — 워크플로우 YAML에 과도한 권한 설정 감지
20. **[v5.1] PreToolUse allow/deny 규칙 일관성** — allow 훅이 deny를 우회하려는 패턴 감지

출력 형식:
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
🛫 프리플라이트 체크
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
CLAUDE.md      ✅ 정상 (7/7 섹션, 52줄)
CLAUDE.md 크기 ✅ 52줄 — 60줄 골든룰 이내
훅             ✅ 정상 (10개, compact/postcompact 훅 포함)
훅 안전성      ✅ Stop 훅에 stop_hook_active 체크 포함
커맨드         ✅ 정상 (11개 등록, 내장 제외)
에이전트       ✅ 정상 (3개, 역할 중복 없음, 모델/메모리/effort 지정됨)
의존성         ⚠️ 1건 — python-dotenv 미설치
템플릿 체인    ✅ 정상 (base → data-pipeline-realtime → custom)
컨텍스트 예산  ✅ 7.9% (목표 10% 이내)
보안           ✅ 인젝션 스캔 훅 + deny 규칙 + PermissionDenied 로깅
비용 설정      ✅ 모델 라우팅 설정됨 (opus: reviewer, sonnet: worker, haiku: explorer)
Auto Mode     ✅ environment 설정됨 + soft_deny 3개 규칙
PostCompact   ✅ PreCompact + PostCompact 쌍 설정됨
Plan Check    ✅ Team 플랜 감지 — Auto Mode/Code Review 사용 가능
Cloud Tasks   ✅ 프롬프트 자기완결성 확인됨 (2개 태스크)
CI/CD         ✅ claude-code-action 워크플로우 권한 최소화 확인
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📸 스냅샷 저장: snap-20260403-143000
💰 예상 일일 비용: ~$6.30 (sonnet 기준, Auto Mode 오버헤드 포함)
☁️ Cloud Tasks 예상 비용: ~$0.50/일 (2개 태스크)
🔧 자동 수정 가능: pip install python-dotenv
   실행할까요? (Y/N)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

(ai-project-system 자동 연계 프로토콜, 감사 모드는 v4와 동일 + [v5] Auto Mode/스케줄링/배경 에이전트 분석 추가)


## 4~5. 레이어 2~3: Scout + Propagator

(v4 내용 그대로 유지 — 스카우트 소스에 [v5] Claude Code /powerup 인터랙티브 레슨, Code Review 기능 추가 탐색)


## 5.5 레이어 4: Learner (학습기)

(v4 내용 그대로 유지 + [v5] 메트릭에 추가:)

```json
{
  "...기존 메트릭...",
  "auto_mode": {
    "enabled": true,
    "permissions_auto_approved": 145,
    "permissions_blocked": 8,
    "permissions_fallback_to_manual": 2,
    "classifier_overhead_tokens": 12000,
    "blocked_patterns": ["git push --force", "rm -rf node_modules"]
  },
  "scheduling": {
    "loop_executions": 6,
    "loop_total_tokens": 18000,
    "scheduled_tasks_completed": 1
  },
  "background_agents": {
    "spawned": 2,
    "completed": 2,
    "partial_results": 0
  },
  "cloud_tasks": {
    "active": 3,
    "completed_runs": 12,
    "failed_runs": 1,
    "total_tokens": 85000
  },
  "auto_fix": {
    "prs_watched": 5,
    "ci_fixes_applied": 8,
    "review_comments_addressed": 3,
    "auto_merges": 2
  },
  "plan_capabilities": {
    "plan_type": "team",
    "auto_mode_available": true,
    "code_review_available": true,
    "cloud_tasks_available": true
  }
}
```


## 5.6 레이어 5: Context Manager

(v4 내용 그대로 유지 + [v5] PostCompact 훅 연동, /context 내장 명령어와 역할 분담, auto-memory 연계)


## 5.7 레이어 6: Orchestrator

(v4 내용 그대로 유지 + [v5] 배경 에이전트 통합, isolation: worktree 구성)


## 5.8 [v5 신규] 레이어 7: Automation Engine

### 커맨드: `/harness auto-mode`, `/harness schedule`, `/harness remote`

Auto Mode, /loop 스케줄링, Remote Control/Channels를 통합 관리하는 레이어.

**`/harness auto-mode`:**
- 프로젝트 유형 분석 → Auto Mode 적합성 판단
- autoMode.environment/allow/soft_deny 자동 생성
- `claude auto-mode critique`로 규칙 검증
- `--dry-run`으로 미리보기

**`/harness schedule`:**
- 프로젝트 유형별 /loop 프리셋 생성
- Desktop Scheduled Tasks 설정 안내
- 비용 예측 포함

**`/harness remote`:**
- Remote Control 설정 가이드
- 장기 실행 세션 최적화 제안
- $CLAUDE_CODE_REMOTE 기반 훅 조건부 동작 설정


## 5.9~5.10 롤백/내보내기

(v4 내용 그대로 유지 + [v5] Auto Mode 설정, 스케줄링 프로파일도 export/import에 포함 + [v5.1] Cloud Tasks 프로파일, CI/CD 템플릿 포함)


## 5.11 [v5.2 추가] 제거 (Uninstall)

### 커맨드: `/harness uninstall`

해당 프로젝트에서 cc-harness가 생성한 모든 파일을 제거한다.

**제거 대상:**
- `.claude/hooks/`의 cc-harness 훅
- `.claude/commands/`의 하네스 커맨드
- `.claude/agents/`의 자동 생성 에이전트
- CLAUDE.md 내 cc-harness 생성 섹션
- Registry의 프로젝트 엔트리

**안전장치:**
- 사용자가 수동 수정한 파일은 제거 전 diff 표시 + 확인 요청
- `--dry-run` 지원 (제거 대상만 나열, 실제 삭제 없음)
- 제거 전 자동 스냅샷 생성 (복원 가능)

**실행 흐름:**
```
/harness uninstall
  → 자동 스냅샷 생성 (snap-pre-uninstall-*)
  → 제거 대상 목록 표시
  → 수동 수정 파일 diff 표시 + 확인 요청
  → 사용자 승인 후 제거 실행
  → Registry에서 프로젝트 엔트리 삭제
  → 완료 메시지 + 스냅샷 ID 표시 (복원용)
```


## 5.12 [v5.1 신규] 레이어 8: Cloud & CI/CD Integration Engine

### 커맨드: `/harness auto-fix`, `/harness cloud-schedule`, `/harness plan-check`, `/harness ci-status`

Cloud Auto-Fix, Cloud Scheduled Tasks, claude-code-action, Code Review를 통합 관리하는 레이어.

**`/harness auto-fix`:**
- Cloud Auto-Fix 설정 가이드 제공
- CI 파이프라인이 Auto-Fix 친화적인지 분석
- Auto-Fix 결과를 Learner 메트릭에 연동

**`/harness cloud-schedule`:**
- 프로젝트 유형별 Cloud Scheduled Tasks 프리셋 생성
- 자기완결적 프롬프트 작성 가이드 (무인 실행 최적화)
- 클라우드 환경 설정 안내 (네트워크, 환경변수, 셋업 스크립트)
- 비용 예측 포함

**`/harness plan-check`:**
- 현재 플랜에서 사용 가능한 기능 자동 감지
- Auto Mode, Code Review, Cloud Tasks 등 기능별 가용성 매핑
- 미지원 기능에 대한 대안 제안

**`/harness ci-status`:**
- claude-code-action 워크플로우 상태 확인
- Auto-Fix PR 현황 요약
- Code Review 결과 조회 (Team/Enterprise)


## 6. Harness Registry [v5: 확장]

### 디렉토리 구조
```
~/.claude/harness-registry/
│
├── current-stack.json
├── guardrails/
│   ├── global-rules.json           # R01~R07
│   ├── type-rules/
│   └── custom-rules/
├── projects/
├── profiles/
│   ├── base.json
│   ├── defaults/
│   └── custom/
├── scout-history/
├── update-queue/
├── snapshots/
├── metrics/
│   └── trading-bot/
│       ├── 2026-04-03.jsonl
│       ├── summary.json
│       ├── context-efficiency.json
│       ├── cost-history.json
│       └── auto-mode-history.json   # [v5] Auto Mode 거부 패턴 히스토리
├── security/
│   ├── injection-patterns.json
│   ├── audit-log.jsonl
│   └── trusted-sources.json
├── ci-templates/
│   ├── github-actions/
│   ├── gitlab-ci/
│   └── pre-commit/
├── auto-mode/                        # [v5 신규]
│   ├── defaults-cache.json          # claude auto-mode defaults 캐시
│   └── type-presets/                # 프로젝트 유형별 Auto Mode 프리셋
├── schedules/                        # [v5 신규]
│   └── type-presets/                # 프로젝트 유형별 /loop 프리셋
├── cloud-tasks/                      # [v5.1 신규]
│   ├── type-presets/                # 프로젝트 유형별 Cloud Tasks 프리셋
│   └── prompt-templates/            # 자기완결적 프롬프트 템플릿
├── ci-templates/                     # [v5.1: 확장]
│   ├── github-actions/              # claude-code-action 워크플로우
│   ├── gitlab-ci/
│   ├── pre-commit/
│   └── auto-fix/                    # [v5.1] Auto-Fix 설정 템플릿
├── plan-capabilities/                # [v5.1 신규]
│   └── capability-map.json          # 플랜별 기능 가용성 매핑
└── changelog.md
```

### 6.1 [v5.2 추가] 레지스트리 스키마 마이그레이션

- `harness-registry/schema-version.json`에 현재 스키마 버전을 기록한다
- cc-harness 업데이트 시 `SessionStart` 훅에서 스키마 버전 비교 → 불일치 시 자동 마이그레이션 스크립트 실행
- 마이그레이션은 항상 **비파괴적** (기존 파일 백업 후 변환)
- `/harness migrate` 커맨드 추가 (수동 트리거용)

**마이그레이션 흐름:**
```
SessionStart → schema-version.json 확인
  → 버전 일치 → 정상 진행
  → 버전 불일치 → 기존 파일 자동 백업 (snapshots/에 저장)
    → migrate.py 실행 → 스키마 변환 → schema-version.json 갱신
    → 마이그레이션 결과 로그 출력
```

### 6.2 [v5.2 추가] 동시 접근 정책

- 레지스트리 쓰기 시 `flock` 기반 파일 잠금 (POSIX 호환)
- 잠금 실패 시 3초 대기 → 재시도 3회 → 실패 시 경고 + 스킵
- `metrics/` 디렉토리는 append-only JSONL이므로 잠금 불필요 (줄 단위 원자성)
- `registry.sh`의 쓰기 함수에 잠금 로직 내장


