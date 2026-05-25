## 7. 기술 구현 요구사항

### 스킬 구조 [v5: 확장]

```
cc-harness/
├── SKILL.md
│
├── core/
│   ├── profiler.sh
│   ├── profiler-utils.py
│   ├── project-types.json
│   ├── registry.sh                    # 파일 잠금(flock) 포함
│   ├── template-resolver.py
│   ├── context-budget.py
│   ├── guardrail-resolver.py
│   ├── cost-tracker.py
│   ├── security-scanner.py
│   └── migrate.py                     # [v5.2] 레지스트리 스키마 마이그레이션
│
├── bootstrapper/
│   ├── generate-claude-md.md
│   ├── generate-rules.md
│   ├── generate-hooks.md              # [v5] 25+ 이벤트 + 신규 필드
│   ├── generate-commands.md            # [v5] /auto-mode-check, /schedule-check 추가
│   ├── generate-agents.md              # [v5] memory/isolation/effort/color/Task()
│   ├── recommend-tools.md              # [v5] Computer Use 의사결정 추가
│   ├── generate-permissions.md         # [v5] Auto Mode 프리셋 포함
│   ├── generate-guardrails.md          # [v5] R06/R07 추가
│   ├── generate-session-bridge.md
│   ├── generate-parallel.md
│   ├── generate-cost-profile.md
│   ├── generate-auto-mode.md           # [v5 신규] Auto Mode 프로파일 생성
│   └── generate-schedule.md            # [v5 신규] /loop 프리셋 생성
│
├── scout/
│   ├── sources.json                    # [v5] /powerup, Code Review 추가
│   ├── scan.sh
│   ├── evaluate.md
│   ├── eval-runner.sh
│   ├── report-template.md
│   └── pattern-detector.py
│
├── propagator/
│   ├── propagate.sh
│   ├── conflict-check.md
│   └── backup.sh
│
├── learner/
│   ├── collect-metrics.sh              # [v5] Auto Mode + 스케줄링 + 배경 에이전트 메트릭
│   ├── analyze.py
│   ├── suggest-improvements.md
│   └── profile-updater.py
│
├── context-manager/
│   ├── budget-calculator.py
│   ├── compaction-advisor.sh
│   ├── post-compact-reinject.sh
│   ├── pre-compact-save.sh
│   ├── post-compact-verify.sh          # [v5 신규] PostCompact 훅 검증
│   ├── session-bridge.sh
│   └── tool-efficiency.py
│
├── orchestrator/
│   ├── parallel-planner.py
│   ├── cost-dashboard.py
│   ├── ci-generator.sh
│   ├── runaway-guard.sh
│   └── security-hardening.py
│
├── automation-engine/                    # [v5 신규]
│   ├── auto-mode-generator.py           # Auto Mode 프로파일 생성
│   ├── auto-mode-validator.sh           # claude auto-mode critique 래퍼
│   ├── schedule-generator.py            # /loop 프리셋 생성
│   ├── remote-advisor.md                # Remote Control 설정 가이드
│   ├── permission-denied-analyzer.py    # 거부 패턴 분석
│   └── plan-capability-checker.py       # [v5.1] 플랜별 기능 가용성 감지 (/usage 파싱 → Auto Mode 진입 시도 → 수동 폴백 → 24시간 TTL 캐시)
│
├── cloud-integration/                     # [v5.1 신규]
│   ├── cloud-tasks-generator.py          # Cloud Scheduled Tasks 프리셋 생성
│   ├── cloud-tasks-prompt-builder.md     # 자기완결적 프롬프트 작성 가이드
│   ├── auto-fix-advisor.md               # Cloud Auto-Fix 설정 가이드
│   ├── github-action-generator.py        # claude-code-action YAML 생성
│   └── code-review-advisor.md            # Code Review 기능 안내
│
├── checker/
│   ├── preflight.sh                     # [v5.1] 20개 항목
│   ├── auto-fix.sh
│   └── snapshot.sh
│
├── exporter/
│   ├── export.sh
│   ├── import.sh
│   └── sanitize.sh
│
├── profiles/
│   ├── base.json
│   └── defaults/
│       ├── data-pipeline-realtime.json
│       ├── automation-bot.json
│       ├── web-frontend.json
│       ├── api-backend.json
│       ├── ml-service.json
│       └── content-agent.json
│
└── commands/
    ├── harness-init.md
    ├── harness-audit.md
    ├── harness-scout.md
    ├── harness-propagate.md
    ├── harness-learn.md
    ├── harness-context.md
    ├── harness-catchup.md
    ├── harness-rollback.md
    ├── harness-export.md
    ├── harness-import.md
    ├── harness-parallel.md
    ├── harness-cost.md
    ├── harness-ci-setup.md
    ├── harness-auto-mode.md             # [v5 신규]
    ├── harness-schedule.md              # [v5 신규]
    ├── harness-remote.md                # [v5 신규]
    ├── harness-auto-fix.md              # [v5.1 신규]
    ├── harness-cloud-schedule.md        # [v5.1 신규]
    ├── harness-plan-check.md            # [v5.1 신규]
    ├── harness-ci-status.md             # [v5.1 신규]
    ├── harness-migrate.md               # [v5.2 신규] 레지스트리 스키마 수동 마이그레이션
    └── harness-uninstall.md             # [v5.2 신규] 프로젝트에서 cc-harness 완전 제거
```

### 설계 원칙

(v4 원칙 1~13 그대로 유지 + 아래 추가)

14. **[v5 추가] "자율성은 점진적으로" 원칙**
    - 새 프로젝트는 acceptEdits로 시작, Learner 데이터가 쌓이면 auto 모드 추천
    - /loop은 보수적 간격(10분+)부터 시작, 비용 데이터 보고 최적화
    - Agent Teams는 서브에이전트 → 배경 에이전트 → Agent Teams 순으로 복잡도 증가

15. **[v5 추가] "내장 기능 우선" 원칙**
    - Claude Code에 내장된 기능(/context, /usage, auto-memory, /plan)이 있으면 중복 구현하지 않음
    - cc-harness는 내장 기능의 **설정/최적화/히스토리 분석**에 집중
    - 예: /context는 현재 세션 최적화, cc-harness는 프로젝트별 추이 분석

16. **[v5 추가] "환경변수를 알아라" 원칙**
    - 최신 Claude Code는 수십 개의 환경변수로 동작을 제어한다
    - cc-harness는 프로젝트 유형별 최적 환경변수 조합을 프로파일에 포함
    - 부록 G의 환경변수 레퍼런스를 항상 최신 상태로 유지

17. **[v5.1 추가] "플랜 인식(Plan-Aware)" 원칙**
    - 모든 기능 생성 전에 사용자 플랜을 확인하고 미지원 기능은 우아하게 스킵
    - Auto Mode(Team), Code Review(Team/Enterprise), Cloud Tasks(전체) 등 기능별 가용성 매핑
    - `/harness plan-check`로 실시간 확인, 하네스 구성 시 자동 반영
    - 미지원 기능에 대해 대안(acceptEdits, 커스텀 리뷰어 에이전트, /loop 등) 제시

18. **[v5.1 추가] "로컬-클라우드 하이브리드" 원칙**
    - 3종 스케줄링(Cloud/Desktop//loop)의 각 특성을 이해하고 최적 조합 제안
    - 무인 실행에는 Cloud Tasks, 로컬 파일 필요 시 Desktop Tasks, 세션 내 임시 작업은 /loop
    - Cloud Auto-Fix와 로컬 CI/CD(claude -p)의 역할 분리

19. **[v5.1 추가] "보안 계층 준수" 원칙**
    - PreToolUse 훅 allow가 deny를 우회하지 않음 (v2.1.90 수정 반영)
    - 관리 정책(managed) 훅이 항상 우선 실행, 오버라이드 불가
    - 훅 소스(settings/plugin/skill) 추적으로 공급망 보안 강화
    - disableSkillShellExecution으로 스킬 내 쉘 실행 차단 가능


### 7.1 [v5.2 추가] 테스트 전략

각 Phase에서 스모크 테스트를 통과해야 다음 Phase로 진행한다.

**Phase별 스모크 테스트 기준 (입력 → 기대 출력 쌍):**

| 대상 | 테스트 방법 | 통과 기준 |
|------|-----------|-----------|
| 훅 스크립트 | 모의 JSON stdin을 파이프로 주입 → exit code + stdout 검증 | exit code가 기대값과 일치 + stdout에 필수 필드 포함 |
| 프로파일러 | 알려진 프로젝트 디렉토리 3종 (빈 디렉토리, Python 프로젝트, Node 프로젝트)으로 프로파일 생성 | 프로파일 JSON 유효 + project_type이 정확히 판별됨 |
| 프리플라이트 | 의도적 결함 프로젝트 (CLAUDE.md 누락, 훅 미설정, 퍼미션 미구성)에서 실행 | 올바른 경고가 올바른 항목에서 발생 |
| 템플릿 상속 | base → type → custom 체인에서 오버라이드 검증 | 하위 설정이 상위를 정확히 오버라이드 + user-override 보존 |
| 레지스트리 I/O | 읽기/쓰기/잠금/마이그레이션 기능 검증 | 데이터 무결성 + 동시 접근 시 충돌 없음 |
| 스냅샷/롤백 | 스냅샷 생성 → 변경 → 롤백 → 원래 상태 일치 확인 | 파일 내용이 스냅샷 시점과 동일 |
| 컨텍스트 예산 | 알려진 컴포넌트 조합으로 예산 계산 | 계산된 비율이 기대값 ±1% 이내 |

**테스트 실행 예시:**
```bash
# 훅 스모크 테스트
echo '{"tool_name":"Bash","input":{"command":"rm -rf /"}}' | .claude/hooks/danger-guard.sh
# → exit 2 기대 (차단)

# 프로파일러 스모크 테스트
cd /tmp/empty-dir && profiler.sh "테스트 프로젝트"
# → project_type: "hybrid" 기대

cd /tmp/python-project && profiler.sh "파이썬 프로젝트"
# → project_type 판별 + stack.language: "python" 기대
```


## 8. 개발 순서

### Phase 1: 기반 구축 (스킬 뼈대 + 레지스트리)
- [ ] SKILL.md 작성 (트리거 조건, 전체 흐름 정의)
- [ ] 글로벌 슬래시 커맨드 22개 생성 [v5.2: 20→22] (init/audit/scout/propagate/learn/context/catchup/rollback/export/import/parallel/cost/ci-setup/auto-mode/schedule/remote/**auto-fix/cloud-schedule/plan-check/ci-status/migrate/uninstall**)
- [ ] Harness Registry 디렉토리 구조 + 읽기/쓰기 유틸리티
- [ ] Guardrail Registry 스키마 정의 + 읽기/쓰기 유틸리티
- [ ] Security Policy Store 초기화
- [ ] **[v5] Auto Mode Config Store 초기화**
- [ ] **[v5] Schedule Registry 초기화**
- [ ] **[v5.1] Cloud Tasks Registry 초기화**
- [ ] **[v5.1] Plan Capability Map 초기화 (플랜별 기능 가용성 매핑)**
- [ ] **[v5.2] schema-version.json 초기화 (레지스트리 스키마 버전 관리)**
- [ ] current-stack.json 초기화
- [ ] jq 의존성 체크 + 안내 로직
- [ ] context-budget.py — 컨텍스트 예산 계산 유틸리티
- [ ] cost-tracker.py — 비용 추적 유틸리티
- [ ] **[v5.2] migrate.py — 레지스트리 스키마 마이그레이션 유틸리티**
- 산출물: 기본 커맨드 동작, 레지스트리 초기화, **스모크 테스트 통과**

### Phase 2: 프로파일러 + 프로파일 라이브러리
- [ ] profiler.sh: 디렉토리 분석 + 사용자 입력 조합 → 프로파일 JSON 생성
- [ ] project-types.json: 프로젝트 유형 분류 기준
- [ ] base.json: 공통 기반 템플릿
- [ ] 기본 프로파일 템플릿 6종 — 각 템플릿에 context_budget, permission_profile, cli_preferences, cost_estimate, parallel_strategy, **[v5] permission_strategy, scheduling, agent_memory_config** 포함
- [ ] template-resolver.py: 상속 체인 해석기
- [ ] MCP vs CLI 매핑 테이블 — Deferred Tool Search + **[v5] Computer Use** 반영
- [ ] 퍼미션 프로파일 템플릿 — 헤드리스 프리셋 + **[v5] Auto Mode 프리셋** 포함
- [ ] 프로파일 저장/불러오기/매칭/유사 프로파일 검색 로직
- 산출물: 프로젝트 유형 자동 판별 + 템플릿 상속 동작, **스모크 테스트 통과**

### Phase 3: 부트스트래퍼 — 환경 생성기 [v5: 대폭 확장]
- [ ] CLAUDE.md 생성기 (60줄 룰 + 3단계 분리 + `<important if>` + 사람 승인 강제)
- [ ] .claude/rules/ 생성기
- [ ] 훅 생성기 (**[v5] 25+ 이벤트 + updatedInput/defer/watchPaths/async + PostCompact + PermissionDenied + TaskCreated**)
- [ ] Anti-Rationalization Gate (**stop_hook_active + last_assistant_message 활용**)
- [ ] 커맨드 생성기 (공통 + 유형별 + **[v5] /auto-mode-check + /schedule-check**)
- [ ] 에이전트 생성기 (**[v5] memory + isolation + effort + color + Task() 제한**)
- [ ] MCP/CLI 추천 엔진 (**[v5] Computer Use 의사결정 추가**)
- [ ] 퍼미션 프로파일 생성기 (**[v5] Auto Mode 프리셋 + 5단계 체계**)
- [ ] 가드레일 규칙 생성기 (**[v5] R06 auto-mode-config + R07 loop-budget**)
- [ ] 세션 브릿지 생성기 (**[v5] auto-memory 역할 분리 + watchPaths**)
- [ ] Agent Teams / /batch 구성 생성기 (**[v5] 배경 에이전트 + isolation: worktree + sparsePaths**)
- [ ] 비용 관리 프로파일 생성기 (**[v5] Auto Mode 오버헤드 + /usage 통합**)
- [ ] **[v5] Auto Mode 프로파일 생성기 (auto-mode-generator.py)**
- [ ] **[v5] 스케줄링 프로파일 생성기 (schedule-generator.py)**
- [ ] --dry-run 모드 구현
- [ ] ai-project-system 자동 연계 프로토콜
- 산출물: /harness init 완전 동작, **스모크 테스트 통과**

### Phase 4: 프리플라이트 체커 + 감사 모드 + 스냅샷
- [ ] preflight.sh: **20개 체크 항목** [v5.1: 16→20] (Auto Mode 설정, PostCompact, PermissionDenied 로깅, Plan Capability, Cloud Tasks 프롬프트, CI/CD 권한, allow/deny 일관성 포함)
- [ ] auto-fix.sh
- [ ] snapshot.sh
- [ ] /harness audit: 갭 분석 + 컨텍스트 효율 + **[v5] Auto Mode 적합성 + 스케줄링 기회 + 배경 에이전트 활용도**
- [ ] /harness rollback
- 산출물: /harness init + audit + rollback 완전 동작, **스모크 테스트 통과**

### Phase 5: 스카우터 + skill-creator 연계
(v4 내용 그대로 유지 + [v5] /powerup, Code Review 기능 탐색 추가)

### Phase 6: 프로파게이터
(v4 내용 그대로 유지 + [v5] Auto Mode 설정 + 스케줄링 프로파일 전파 호환성)

### Phase 7: 러너 (학습기)
- [ ] collect-metrics.sh: Stop 훅 연동 (컨텍스트 + 비용 + **[v5] Auto Mode + 스케줄링 + 배경 에이전트**)
- [ ] analyze.py: 메트릭 집계 + **[v5] Auto Mode 거부 패턴 분석 + /loop 비용 효율 분석**
- [ ] suggest-improvements.md
- [ ] profile-updater.py: **[v5] Auto Mode 규칙 최적화 제안 포함**
- 산출물: /harness learn 완전 동작, **스모크 테스트 통과**

### Phase 8: 컨텍스트 매니저
(v4 내용 그대로 유지 + **[v5] post-compact-verify.sh + /context 연동 + auto-memory 연계**)

### Phase 9: 오케스트레이터
(v4 내용 그대로 유지 + **[v5] 배경 에이전트 통합**)

### Phase 10: [v5 신규] Automation Engine
- [ ] auto-mode-generator.py: 프로젝트 유형별 Auto Mode 프로파일 생성
- [ ] auto-mode-validator.sh: `claude auto-mode critique` 래퍼
- [ ] schedule-generator.py: /loop 프리셋 + Scheduled Tasks 안내
- [ ] remote-advisor.md: Remote Control 설정 가이드
- [ ] permission-denied-analyzer.py: 거부 패턴 분석 + Learner 연동
- [ ] /harness auto-mode + /harness schedule + /harness remote 완전 동작
- [ ] **[v5.1] plan-capability-checker.py: 플랜별 기능 가용성 자동 감지**
- 산출물: Automation Engine 레이어 완전 동작, **스모크 테스트 통과**

### Phase 10.5: [v5.1 신규] Cloud & CI/CD Integration Engine
- [ ] cloud-tasks-generator.py: 프로젝트 유형별 Cloud Scheduled Tasks 프리셋 생성
- [ ] cloud-tasks-prompt-builder.md: 자기완결적 프롬프트 작성 가이드
- [ ] auto-fix-advisor.md: Cloud Auto-Fix 설정/활용 가이드
- [ ] github-action-generator.py: claude-code-action 워크플로우 YAML 자동 생성
- [ ] code-review-advisor.md: Code Review 기능 설정 안내 (플랜 체크 포함)
- [ ] /harness auto-fix + /harness cloud-schedule + /harness plan-check + /harness ci-status 완전 동작
- 산출물: Cloud & CI/CD Integration Engine 완전 동작, **스모크 테스트 통과**

### Phase 11: 내보내기/가져오기 + 통합
- [ ] export/import (가드레일 + 보안 + 비용 + **[v5] Auto Mode + 스케줄링** + **[v5.1] Cloud Tasks + CI/CD 템플릿** 포함)
- [ ] ai-project-system 연계 검증
- [ ] Superpowers 연계 확인
- [ ] skill-creator 연계 확인
- [ ] 전체 컨텍스트 효율 통합 테스트
- [ ] 전체 비용 효율 통합 테스트
- [ ] 보안 통합 테스트
- [ ] Agent Teams + 배경 에이전트 통합 테스트
- [ ] **[v5] Auto Mode 통합 테스트 (분류기 + 훅 상호작용)**
- [ ] **[v5] /loop 통합 테스트 (비용 + 컨텍스트 누적)**
- [ ] **[v5.1] Cloud Auto-Fix 통합 테스트 (PR 생성 → CI 실패 → 자동 수정 흐름)**
- [ ] **[v5.1] Cloud Scheduled Tasks 통합 테스트 (프롬프트 자기완결성 검증)**
- [ ] **[v5.1] claude-code-action 워크플로우 통합 테스트**
- [ ] **[v5.1] Plan Capability 체크 통합 테스트 (Pro/Team/Enterprise 시나리오)**
- [ ] **[v5.1] PreToolUse allow/deny 우선순위 통합 테스트 (v2.1.90 수정 반영)**
- [ ] **[v5.2] /harness uninstall 동작 검증 (제거 대상 정확성, --dry-run, 스냅샷 복원)**
- [ ] **[v5.2] /harness migrate 동작 검증 (스키마 버전 비교, 비파괴적 마이그레이션)**
- [ ] 실제 프로젝트(trading-bot)에서 전체 흐름 테스트
- [ ] changelog.md 자동 기록 로직
- [ ] 이 시스템 자체의 CLAUDE.md 작성 (유지보수용)
- 산출물: 전체 시스템 통합 동작, **스모크 테스트 통과**

### Phase 12: (미래) 플러그인 패키징
- [ ] 스킬을 플러그인 형태로 변환
- [ ] 마켓플레이스 배포 준비
- [ ] README, 설치 가이드, 예시 작성


## 9. 중요 지시사항

1. 이 프롬프트의 내용을 기반으로, **Phase 1부터 순서대로** 개발하라.
2. 각 Phase 시작 전에 해당 Phase의 구체적 계획서를 작성하고 승인을 받아라.
3. 각 Phase 완료 시 결과물을 보여주고, 프리플라이트 체크를 실행하고, 다음 Phase 진행 여부를 확인하라.
4. 실제로 동작하는 코드를 작성하라. 플레이스홀더나 TODO 주석만 남기지 마라.
5. 모든 셸 스크립트는 POSIX 호환으로 작성하되, **JSON 처리는 jq를 사용하라** (jq 미설치 시 안내).
6. 기존 ai-project-system 스킬과 충돌하지 않도록 주의하라. **연계 프로토콜을 준수하라.**
7. Superpowers가 이미 설치되어 있다고 가정하고, 그 영역을 침범하지 마라.
8. 보안 규칙을 철저히 지켜라. **프롬프트 인젝션 방어 훅을 모든 프로젝트에 포함하라.**
9. skill-creator의 eval 프레임워크를 Scout 레이어에서 활용하라.
10. 모든 변경 커맨드에 --dry-run 플래그를 구현하라.
11. 복잡한 JSON 로직은 Python으로, 단순 파일 조작은 쉘로 분리하라.
12. CLAUDE.md 생성 시 반드시 60줄 골든룰을 적용하라. 에이전트가 CLAUDE.md를 직접 수정하지 못하게 하라.
13. 모든 프로젝트에 Post-Compaction 훅(SessionStart compact)을 필수 포함하라. **[v5] PostCompact 훅도 포함하라.**
14. MCP 추천 시 CLI 대안을 먼저 검토하라. **[v5] Computer Use는 최후 수단으로만.**
15. 서브에이전트에 model 필드를 명시하라. **[v5] memory, effort, color, isolation 필드도 포함하라.**
16. 훅 생성 시 전체 라이프사이클 이벤트(**[v5] 25+개**)와 4가지 핸들러 전체를 고려하라. 모든 Stop 훅에 stop_hook_active 안전장치를 포함하라.
17. 가드레일 규칙은 JSON으로 선언적 정의. **[v5] R06(Auto Mode), R07(loop 비용)을 기본 규칙에 포함하라.**
18. 비용 메트릭을 모든 세션에서 자동 수집하라. **[v5] Auto Mode 분류기 오버헤드도 추적하라.**
19. Agent Teams 관련 설정은 Opus 4.6 모델 접근이 확인된 경우에만 생성하라.
20. CI/CD 파이프라인에서 헤드리스 모드 사용 시 반드시 --max-turns와 --allowedTools를 명시하라. **[v5] --bare 모드와 MCP_CONNECTION_NONBLOCKING도 고려하라.**
21. **[v5 추가] Auto Mode 설정은 반드시 .claude/settings.local.json에 생성하라 (공유 settings.json 금지).**
22. **[v5 추가] /loop 프리셋의 최소 간격은 5분으로 제한하라.**
23. **[v5 추가] 내장 기능(/context, /usage, auto-memory, /plan)과 중복되는 기능을 구현하지 마라. 설정/최적화/히스토리에 집중하라.**
24. **[v5.1 추가] Auto Mode는 Team 플랜 전용 (2026-04-03 기준). Pro/Max에서는 해당 설정을 생성하지 마라. `/harness plan-check`로 가용성 확인 후 조건부 생성하라.**
25. **[v5.1 추가] Cloud Scheduled Tasks의 프롬프트는 반드시 자기완결적(self-contained)으로 작성하라. 무인 실행이므로 대화형 질문 불가.**
26. **[v5.1 추가] Cloud Tasks의 최소 간격은 1시간이다. 1시간 미만은 /loop (세션 내) 또는 Desktop Tasks (로컬)를 안내하라.**
27. **[v5.1 추가] claude-code-action 워크플로우에서 권한은 작업별 최소 원칙을 따르라. contents: write는 코드 수정 시에만.**
28. **[v5.1 추가] PreToolUse 훅의 "allow" 반환이 deny 규칙을 우회하지 않음을 전제하라 (v2.1.90에서 수정됨).**
29. **[v5.1 추가] 신규 내장 커맨드(/rewind, /copy N, /schedule, /powerup)를 커스텀 커맨드로 중복 구현하지 마라.**
30. **[v5.1 추가] 스킬 보안이 필요한 프로젝트에서는 `disableSkillShellExecution` 설정을 안내하라.**
31. **[v5.2 추가] 모든 레이어에 실패 시 폴백 경로를 구현하라. 조용히 실패하지 마라.** 섹션 2.1의 폴백 정책 테이블을 준수하라.
32. **[v5.2 추가] cc-harness 자체의 컨텍스트 비용이 전체 상시 점유 예산의 3% 이내가 되도록 커맨드/스킬 로딩을 최적화하라.** 일일 1회 미만 사용 커맨드는 `disable-model-invocation: true`를 기본 설정한다.
```

---

## 부록 A: 프롬프트 커스터마이징 가이드

(v3/v4 내용 그대로 유지)

---

## 부록 B: 외부 스킬 연계 매트릭스

(v3/v4 내용 그대로 유지)

---

## 부록 C: 기술 의존성 정리 [v5.1: 확장]

| 도구 | 용도 | 필수/선택 | 미설치 시 동작 |
|------|------|-----------|---------------|
| `jq` | 쉘에서 JSON 처리 | **필수** | 첫 실행 시 설치 안내 |
| `python3` | 복잡 로직 (템플릿, 메트릭, 컨텍스트, 비용, Auto Mode) | **필수** | 에러 + 설치 안내 |
| `git` | 프로젝트 상태 분석, 스냅샷, 세션 브릿지, 워크트리 | 권장 | git 없으면 해당 기능 스킵 |
| `tar` | export/import 패키징 | 선택 | export/import 미지원 안내 |
| **`/loop` [v5]** | **자동 스카우팅, 반복 모니터링** | **권장** | **수동 실행 + crontab 대안 안내** |
| **Remote Control [v5]** | **원격 세션 감시** | **선택** | **로컬 세션만 사용** |
| **Cloud Scheduled Tasks [v5.1]** | **무인 반복 작업 (컴퓨터 꺼져도)** | **권장** | **/loop + Desktop Tasks 대안 안내** |
| **claude-code-action [v5.1]** | **GitHub CI/CD 자동화** | **선택** | **헤드리스 모드 (claude -p) 대안 안내** |
| **Agent SDK [v5.1]** | **커스텀 에이전트 빌드** | **선택** | **스킬/커맨드 기반 대안** |

---

## 부록 D: 안티패턴 가이드 [v5: 확장]

cc-harness가 **절대 생성하면 안 되는** 패턴들:

| 안티패턴 | 문제 | 올바른 대안 |
|---------|------|-----------|
| 150줄 이상 CLAUDE.md | 규칙 절반이 무시됨 | 60줄 + .claude/rules/ 분리 |
| MCP 서버 6개 이상 동시 연결 | 컨텍스트 대량 소모 | 3~5개 이내 + CLI 우선 |
| 범용 서브에이전트 (qa-agent) | 범위 넓어 효과 미미 | 특화 에이전트 (build-error-resolver) |
| 10개 이상 커스텀 커맨드 | 컨텍스트 비용 + 혼란 | 핵심만, 나머지는 스킬로 |
| SessionStart에 전체 문서 로드 | 컨텍스트 즉시 포화 | 핵심만 + 온디맨드 |
| 포맷터 훅 무한 실행 | 160K 토큰 소모 | async 실행 또는 수동 포맷 |
| CLAUDE.md에 "절대 하지마라" 반복 | advisory이므로 무시 가능 | 훅으로 100% 강제 |
| Post-Compaction 훅 없음 | 규칙 완전 소실 | SessionStart(compact) 필수 |
| Stop 훅에서 stop_hook_active 미체크 | 무한루프 | 모든 Stop 훅에 안전장치 |
| 모든 서브에이전트에 opus | 비용 폭증 | 태스크별 모델 라우팅 |
| Agent Teams 남용 | 7x 토큰 비용 | 진짜 필요한 경우만 |
| 에이전트가 CLAUDE.md 직접 수정 | 성공률↓ 비용↑ | 초안→사람 검토/승인 |
| 헤드리스에서 --max-turns 미지정 | 런어웨이 위험 | 항상 명시 |
| 외부 스킬 무검증 설치 | 악성 코드 위험 | 소스 검토 후 설치 |
| settings.json 강제 가능 규칙을 CLAUDE.md에 | 이중 관리 | settings.json 활용 |
| **[v5] Auto Mode에서 광범위 allow 규칙** | **분류기 우회 + 보안 취약** | **environment 설정으로 신뢰 범위 명시** |
| **[v5] /loop 1분 간격 남용** | **토큰 비용 폭증** | **최소 5분 간격, 중요 작업만** |
| **[v5] --bare를 일반 세션에 사용** | **훅/스킬/플러그인 전부 비활성화** | **CI/CD 스크립트 전용** |
| **[v5] 배경 에이전트 무한 생성** | **메모리 누수 + 비용** | **동시 3개 이내** |
| **[v5] Computer Use를 MCP 대안으로** | **느리고 불안정, 비용 높음** | **CLI→MCP→API→Computer Use 순** |
| **[v5] 에이전트 memory 전부 user 스코프** | **프로젝트간 오염** | **대부분 project, 글로벌만 user** |
| **[v5] PostCompact 없이 PreCompact만** | **컴팩션 후 검증 불가** | **PreCompact+PostCompact 쌍** |
| **[v5] Auto Mode를 .claude/settings.json에 설정** | **체크인 시 보안 위험** | **settings.local.json에만** |
| **[v5.1] Pro/Max에서 Auto Mode 의존 설계** | **플랜 미지원 시 전체 하네스 실패** | **Auto Mode를 선택적(optional)으로 구현** |
| **[v5.1] Cloud Tasks 1시간 미만 간격 시도** | **크론 표현식 거부됨** | **최소 1시간 간격, 더 빠르면 /loop 사용** |
| **[v5.1] Auto-Fix에서 auto-merge 무조건 활성화** | **리뷰 없이 코드 병합 위험** | **CI 통과만 보장, merge는 수동 or 엄격한 규칙** |
| **[v5.1] claude-code-action에 contents: write 무조건** | **리뷰 전용 작업에 과도한 권한** | **작업별 최소 권한 매핑** |
| **[v5.1] Cloud Tasks 프롬프트에 대화형 가정** | **무인 실행이므로 질문 응답 불가** | **자기완결적(self-contained) 프롬프트 작성** |
| **[v5.1] PreToolUse "allow"를 deny 우회 수단으로** | **v2.1.90에서 수정됨. deny 규칙 항상 우선** | **allow는 추가 허용일 뿐, deny 무시 불가** |
| **[v5.1] 공개 레포에서 ACTIONS_STEP_DEBUG** | **모든 도구 실행 출력 공개 노출** | **공개 레포에서 디버그 로깅 금지** |

---

## 부록 E: 훅 JSON 출력 형식 레퍼런스 [v5: 확장]

**PreToolUse / PermissionRequest 출력:**
```json
{
  "decision": "approve" | "block" | "deny",
  "reason": "사유 설명 (block/deny 시 Claude에게 전달)"
}
```

**[v5] PreToolUse updatedInput (도구 입력 변환):**
```json
{
  "updatedInput": {
    "command": "git push --dry-run"
  }
}
```

**[v5] PreToolUse defer (헤드리스 일시 중지):**
```json
{
  "permissionDecision": "defer"
}
```

**[v5] PreToolUse AskUserQuestion 응답 (헤드리스):**
```json
{
  "permissionDecision": "allow",
  "updatedInput": "사용자 응답 텍스트"
}
```

**Stop 훅 출력:**
```json
{
  "decision": "block",
  "reason": "작업이 완료되지 않았습니다. 다음을 수행하세요: ..."
}
```

**SessionStart 출력:** [v5: watchPaths 추가]
```json
{
  "watchPaths": ["package.json", ".env", "tsconfig.json"],
  "additionalContext": "현재 브랜치: main, 마지막 커밋: abc1234, 미커밋 파일: 3개"
}
```

**[v5] PermissionDenied 출력:**
```json
{
  "retry": true
}
```

**공통 exit 코드:**
| Exit Code | 의미 |
|-----------|------|
| 0 | 성공 / 허용 |
| 1 | 비차단 오류 (경고만, verbose 모드에서만 표시) |
| 2 | **차단** (PreToolUse: 도구 차단, Stop: 작업 계속 강제, TaskCreated: 에이전트 생성 차단) |

**[v5.1] 훅 실행 우선순위 (v2.1.90 수정 반영):**
1. **관리 정책(managed) 훅** — 오버라이드 불가, 항상 최우선
2. **글로벌 훅** (~/.claude/settings.json)
3. **프로젝트 훅** (.claude/settings.json)
4. **플러그인/스킬 훅**

**[v5.1] 중요: PreToolUse에서 "allow" 반환 시에도 deny 퍼미션 규칙은 여전히 적용됨.** Enterprise 관리 설정 포함. 이전에는 allow가 deny를 우회할 수 있었으나 v2.1.90에서 수정됨.

---

## 부록 F: 비용 참조표 (2026년 4월 기준) [v5.1: 정확한 가격 + 신규 항목]

| 모델 | 입력 (1M 토큰) | 출력 (1M 토큰) | 컨텍스트 |
|------|---------------|---------------|---------|
| Opus 4.6 | $15.00 | $75.00 | 1M |
| Sonnet 4.6 | $3.00 | $15.00 | 1M |
| Haiku 4.5 | $0.80 | $4.00 | 200K |

- 프롬프트 캐싱: 캐시 히트 시 입력 비용의 10%
- Batch API: 모든 토큰 비용 50% 할인 (24시간 내 처리)
- **[v5.1] Batch API 300K 출력 토큰**: output-300k-2026-03-24 베타 헤더로 Opus 4.6/Sonnet 4.6에서 최대 300K 출력 가능
- Agent Teams: 표준 세션 대비 약 7x 토큰 소모
- **[v5] Auto Mode 분류기: 매 도구 호출마다 Sonnet 4.6 추가 토큰 소모 (~5% 오버헤드)**
- **[v5] /loop 반복: 각 반복마다 독립 토큰 소모. 간격 최소 5분 권장**
- **[v5.1] Cloud Scheduled Tasks: 매 실행마다 fresh clone + 독립 세션. 매일 1회가 기본**
- **[v5.1] Cloud Auto-Fix: PR당 CI 수정 루프에서 다수 토큰 소모 가능. 단순 린트 오류는 저렴, 복잡한 실패는 고비용**
- **[v5.1] Code Review: 높은 토큰 비용 보고됨. 선택적 사용 권장**
- **[v5.1] Extra Usage (종량제): 플랜 한도 초과 시 API 요금으로 전환. 월간 상한 설정 가능**

**[v5.1] 플랜별 사용량 구조:**
| 플랜 | 월 비용 | Claude Code 포함 | Auto Mode | Code Review | Cloud Tasks |
|------|--------|-----------------|-----------|-------------|-------------|
| Pro | $20 | ✅ (공유 한도) | ❌ | ❌ | ✅ |
| Max 5x | $100 | ✅ (5x 한도) | ❌ | ❌ | ✅ |
| Max 20x | $200 | ✅ (20x 한도) | ❌ | ❌ | ✅ |
| Team | $30/user | ✅ | ✅ (리서치) | ✅ | ✅ |
| Enterprise | 문의 | ✅ | 🔄 롤아웃 | ✅ | ✅ |
| API | 종량제 | ✅ | 🔄 롤아웃 | ❌ | ❌ |

cc-harness는 `/harness plan-check` 커맨드로 현재 플랜 기능 가용성을 확인하고, 하네스 구성 시 미지원 기능을 자동 스킵한다.

---

## 부록 G: [v5 추가] 설정/환경변수 레퍼런스 [v5.1: 대폭 확장]

### 핵심 settings.json 설정

| 설정 | 용도 | 위치 |
|------|------|------|
| `permissions.allow/deny` | 도구 권한 | .claude/settings.json |
| `permissions.defaultMode` | 기본 퍼미션 모드 (acceptEdits/plan만) | .claude/settings.json |
| `autoMode.environment` | Auto Mode 신뢰 환경 | settings.local.json만 |
| `autoMode.allow/soft_deny` | Auto Mode 규칙 | settings.local.json만 |
| `worktree.sparsePaths` | 모노레포 sparse-checkout | .claude/settings.json |
| `autoMemoryDirectory` | auto-memory 커스텀 디렉토리 | 사용자 설정 |
| `disableAllHooks` | 모든 훅 비활성화 | 디버깅용 |
| `deniedMcpServers` | MCP 서버 차단 | .claude/settings.json |
| `modelOverrides` | 모델 ID 매핑 (Bedrock/Vertex) | Enterprise |
| `attribution.commit` | Co-Authored-By 설정 | .claude/settings.json |
| `feedbackSurveyRate` | 설문 샘플 비율 | Enterprise |
| **`disableSkillShellExecution` [v5.1]** | **스킬/커맨드/플러그인의 인라인 쉘 실행 차단** | **.claude/settings.json** |

### 핵심 환경변수

| 환경변수 | 용도 |
|---------|------|
| `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` | Agent Teams 활성화 |
| `CLAUDE_CODE_REMOTE` | 원격 환경 감지 (훅에서 조건부 사용) |
| `CLAUDE_CODE_DISABLE_CRON` | /loop 비활성화 |
| `CLAUDE_CODE_NO_FLICKER` | 플리커 없는 렌더링 |
| `CLAUDE_CODE_PLUGIN_KEEP_MARKETPLACE_ON_FAILURE` | 오프라인 마켓플레이스 캐시 유지 |
| `MCP_CONNECTION_NONBLOCKING` | -p 모드에서 MCP 연결 대기 스킵 |
| `CLAUDE_ENV_FILE` | 환경 영속 파일 |
| `MAX_THINKING_TOKENS` | thinking 토큰 상한 |
| `OTEL_LOG_TOOL_DETAILS` | OpenTelemetry 상세 로깅 |
| `CLAUDE_CODE_MAX_OUTPUT_TOKENS` | 최대 출력 토큰 |
| **`CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS` [v5.1]** | **anthropic-beta 헤더 비활성화 (서드파티 게이트웨이용)** |
| **`ANTHROPIC_API_KEY` [v5.1]** | **--bare 모드에서 필수 (또는 apiKeyHelper)** |
| **`X-Claude-Code-Session-Id` [v5.1]** | **API 요청 헤더로 자동 추가 — 프록시에서 세션별 집계 가능** |

### [v5.1 추가] 주요 신규 CLI 커맨드 (v2.1.89~v2.1.91)

| 커맨드 | 용도 |
|--------|------|
| `/powerup` | 인터랙티브 Claude Code 기능 학습 (애니메이션 데모) |
| `/rewind` | 대화를 되감아 코드 변경사항 되돌리기 |
| `/copy N` | N번째 최근 어시스턴트 응답 복사 |
| `/schedule` | Cloud Scheduled Tasks 생성/관리 |
| `/loop` | 세션 내 반복 작업 |
| `/fast` | Sonnet 4.6 전환 (빠른 모드) |
| `"Summarize from here"` | 메시지 선택기에서 부분 대화 요약 |
| `claude auto-mode defaults` | Auto Mode 내장 기본 규칙 확인 |
| `claude auto-mode config` | 실제 적용 중인 Auto Mode 규칙 확인 |
| `claude auto-mode critique` | AI가 커스텀 Auto Mode 규칙의 문제점 분석 |

### [v5.1 추가] MCP 도구 결과 크기 오버라이드

v2.1.91에서 MCP 도구가 `_meta["anthropic/maxResultSizeChars"]` 어노테이션으로 최대 500K까지 결과를 반환할 수 있게 됨. DB 스키마 등 큰 결과가 잘리지 않도록 설정 가능.

### [v5.1 추가] 플러그인 bin/ 실행파일

플러그인이 `bin/` 디렉토리에 실행파일을 포함하면 Bash 도구에서 직접 호출 가능. cc-harness가 플러그인 패키징 시(Phase 12) 활용.

### [v5.1 추가] VCS 지원 확장

- **Jujutsu (.jj)**: VCS 디렉토리 자동 제외
- **Sapling (.sl)**: VCS 디렉토리 자동 제외
- Git, Jujutsu, Sapling 모두 Grep/파일 자동완성에서 메타데이터 디렉토리 제외
