# cc-harness 개발 진행 상태

## Phase 진행
- ✅ Phase 1: 기반 구축 (커맨드 22개 + 레지스트리) — 2026-04-03 완료
- ✅ Phase 2: 프로파일러 + 프로파일 라이브러리 — 2026-04-03 완료
- ✅ Phase 3: 부트스트래퍼 — 환경 생성기 — 2026-04-03 완료
- ✅ Phase 4: 프리플라이트 체커 + 감사 + 스냅샷 — 2026-04-03 완료
- ✅ Phase 5: 스카우터 + skill-creator 연계 — 2026-04-04 완료
- ✅ Phase 6: 프로파게이터 — 2026-04-04 완료
- ✅ Phase 7: 러너 (학습기) — 2026-04-04 완료
- ✅ Phase 8: 컨텍스트 매니저 — 2026-04-04 완료
- ✅ Phase 9: 오케스트레이터 — 2026-04-04 완료
- ✅ Phase 10: Automation Engine — 2026-04-04 완료
- ✅ Phase 10.5: Cloud & CI/CD Integration — 2026-04-04 완료
- ✅ Phase 11: 통합 테스트 + export/import + uninstall — 2026-04-04 완료
- ❌ Phase 12: (미래) 플러그인 패키징

## Phase 1 산출물
- SKILL.md: 스킬 진입점 (트리거 조건, 22개 커맨드)
- core/registry.sh: 레지스트리 초기화/읽기/쓰기/잠금/스냅샷 (POSIX sh)
- core/guardrail-resolver.py: 가드레일 규칙 조회/매칭
- core/context-budget.py: 컨텍스트 예산 계산 + 한도 경고
- core/cost-tracker.py: 모델별 비용 계산 (캐시/배치/Auto Mode 반영)
- core/migrate.py: 레지스트리 스키마 마이그레이션 (비파괴적)
- profiles/base.json: 공통 기반 프로파일 템플릿
- commands/ 22개: 6개 활성 스텁 + 16개 disable-model-invocation
- tests/ 5개 스위트 (25개 테스트)

## Phase 2 산출물
- core/profiler.sh: 디렉토리 분석 + 프로젝트 유형 판별 + 프로파일 JSON 생성
- core/project-types.json: 10종 프로젝트 유형 분류 기준 (파일 시그니처 + 키워드)
- core/template-resolver.py: 상속 체인 해석기 (base → type → custom, user-override 보존)
- core/profiler-utils.py: 프로파일 CRUD + 유사 프로파일 검색 (save/load/list/match/delete)
- profiles/defaults/ 6종: data-pipeline-realtime, automation-bot, web-frontend, api-backend, ml-service, content-agent
- profiles/mcp-cli-map.json: 13개 서비스 CLI 우선 매핑
- profiles/permission-presets.json: 헤드리스 4종 + Auto Mode 4종 프리셋
- tests/ 3개 추가 스위트 (총 8개 스위트, 48개 테스트)

## Phase 3 산출물
- bootstrapper/generate-claude-md.md: CLAUDE.md 생성기 (60줄 룰, 3단계 분리, 사람 승인)
- bootstrapper/generate-rules.md: .claude/rules/ 오버플로 생성기
- bootstrapper/generate-hooks.md: 훅 생성기 (25+ 이벤트, Anti-Rationalization Gate)
- bootstrapper/generate-commands.md: 커맨드 생성기 (공통 12개 + 유형별)
- bootstrapper/generate-agents.md: 에이전트 생성기 (model/memory/isolation/effort/color)
- bootstrapper/recommend-tools.md: MCP/CLI 추천 (4단계 의사결정 트리)
- bootstrapper/generate-permissions.md: 퍼미션 프로파일 (5단계 + Auto Mode)
- bootstrapper/generate-guardrails.md: 가드레일 규칙 (타입별/커스텀)
- bootstrapper/generate-session-bridge.md: 세션 브릿지 (auto-memory + watchPaths)
- bootstrapper/generate-parallel.md: 병렬 실행 (서브에이전트→배경→Agent Teams)
- bootstrapper/generate-cost-profile.md: 비용 관리 (모델 라우팅 + effort + 비용 게이트)
- bootstrapper/generate-auto-mode.md: Auto Mode 프로파일 (Team 플랜 전용)
- bootstrapper/generate-schedule.md: 스케줄링 (/loop + Desktop + Cloud Tasks)
- commands/harness-init.md: 완전 구현 (12단계 오케스트레이션 + --dry-run + 승인 게이트)
- tests/ 1개 추가 스위트 (총 9개 스위트, 65개 테스트)

## Phase 4 산출물
- checker/preflight.sh: 20개 체크 항목 (CLAUDE.md/훅/에이전트/보안/Auto Mode/Plan/Cloud Tasks/CI-CD/allow-deny 등)
- checker/auto-fix.sh: 자동 수정 (hook 실행권한, settings.json 생성, deny 규칙, venv/npm, .env 복사 등)
- checker/snapshot.sh: 프로젝트+레지스트리 스냅샷 CRUD (create/list/restore + metadata + --dry-run)
- commands/harness-audit.md: 감사 모드 완전 구현 (갭 분석 + 컨텍스트 효율 + Auto Mode 적합성 + 스케줄링 기회 + 배경 에이전트 활용도)
- commands/harness-rollback.md: 롤백 완전 구현 (스냅샷 목록 + 검증 + 안전 스냅샷 + 복원 + 프리플라이트 재검증)
- tests/test-checker.sh: 32개 테스트 전부 PASS
- tests/ 총 10개 스위트, 97개 테스트 전부 PASS

## Phase 5 산출물
- scout/sources.json: 10개 탐색 소스 정의 (npm/pip/cargo/go/MCP/CLI/powerup/Code Review/GitHub Actions/Anthropic Docs)
- scout/scan.sh: 소스 스캐너 (언어 자동 감지, 캐시 관리, JSON 출력, 이력 기록)
- scout/pattern-detector.py: 10종 패턴 분석 (테스트/린터/CI/DB/시크릿/모노레포/Docker/API/세션브릿지/대규모코드)
- scout/evaluate.md: 5축 평가 프롬프트 (호환성/가치/비용/위험/성숙도, skill-creator 연동)
- scout/eval-runner.sh: 평가 실행기 (스캔+패턴 통합 평가, 가중 점수 산출, 등급 분류)
- scout/report-template.md: 보고서 템플릿 (강력추천/추천/참고 분류)
- commands/harness-scout.md: 완전 구현 (7단계 흐름, 10개 소스, 0건 정상 종료, 에러 처리)
- tests/test-scout.sh: 53개 테스트 전부 PASS
- tests/ 총 11개 스위트, 전부 PASS

## Phase 6 산출물
- propagator/propagate.sh: 전파 오케스트레이터 (큐 읽기→백업→적용→검증→로그, deep_merge/overwrite, --dry-run/--json/--target/--update)
- propagator/backup.sh: 전파 전 스냅샷 생성기 (checker/snapshot.sh 위임)
- propagator/conflict-check.md: 충돌 감지 프롬프트 (5종 충돌 유형, 해결 전략, JSON 출력 형식)
- commands/harness-propagate.md: 완전 구현 (7단계 흐름, Auto Mode/스케줄 전파, 에러 처리, 롤백)
- tests/test-propagator.sh: 43개 테스트 전부 PASS
- tests/ 총 12개 스위트, 193개 테스트 전부 PASS

## Phase 7 산출물
- learner/collect-metrics.sh: Stop 훅 연동 메트릭 수집기 (컨텍스트/비용/Auto Mode/스케줄링/배경에이전트/Cloud Tasks/Auto-Fix, stdin/파일 입력, --json)
- learner/analyze.py: 메트릭 집계 + 7개 영역 분석 (컨텍스트/비용/Auto Mode 거부 패턴/스케줄링 효율/배경 에이전트/Cloud Tasks/Auto-Fix)
- learner/suggest-improvements.md: 개선 제안 프롬프트 (7개 영역, 우선순위 분류, 실행 가능한 커맨드 포함)
- learner/profile-updater.py: 프로파일 업데이트 제안 생성기 (Auto Mode 규칙 최적화, --dry-run, 제안 저장)
- commands/harness-learn.md: 완전 구현 (7단계 흐름, Stop 훅 연동, --full/--days/--apply 옵션, 에러 처리)
- tests/test-learner.sh: 74개 테스트 전부 PASS
- tests/ 총 13개 스위트, 267개 테스트 전부 PASS

## Phase 8 산출물
- context/budget-analyzer.sh: 컨텍스트 예산 분석기 (CLAUDE.md/rules/MCP/스킬/auto-memory/커맨드/SessionStart 토큰 측정, core/context-budget.py 래핑, 레지스트리 히스토리, cc-harness 자체 오버헤드 분리)
- context/compact-manager.sh: 컴팩션 관리기 (5개 서브커맨드: pre-compact/post-compact/generate-reinject/compact-status/recommend, 회로차단기 3회 감지)
- context/post-compact-verify.sh: 컴팩션 후 무결성 검증 (CLAUDE.md 매칭, rules 파일 수 비교, 상태 신선도)
- context/session-bridge.sh: 세션 브릿지 관리기 (5개 서브커맨드: create-progress/update-progress/create-handoff/load-session/status, watchPaths 감지, auto-memory 중복 감지)
- context/optimize-suggestions.md: 최적화 제안 프롬프트 (5개 분석 영역, 우선순위 분류)
- commands/harness-context.md: 완전 구현 (7단계 흐름, 예산 분석 + 컴팩션 + 세션 브릿지 + 최적화 + 히스토리 추이)
- commands/harness-catchup.md: 완전 구현 (7단계 흐름, git 상태 + PROGRESS + SESSION-HANDOFF + watchPaths + 스모크 테스트)
- tests/test-context.sh: 79개 테스트 전부 PASS
- tests/ 총 14개 스위트, 346개 테스트 전부 PASS

## Phase 9 산출물
- orchestrator/workflow.sh: 워크플로우 오케스트레이터 (5개 서브커맨드: init-flow/audit-flow/session-start/session-stop/status, 레이어 간 조율, --dry-run)
- orchestrator/parallel-planner.sh: 병렬 실행 계획기 (5개 서브커맨드: recommend/plan-teams/plan-batch/plan-background/estimate-cost, Agent Teams 3-5 에이전트, /batch 최대 10 병렬)
- orchestrator/cost-manager.sh: 비용 관리기 (5개 서브커맨드: analyze/routing/daily-check/set-limit/effort-recommend, 모델별 가격, 일일 한도)
- orchestrator/worktree-manager.sh: 워크트리 관리기 (5개 서브커맨드: create/remove/list/cleanup/setup-agents, sparse-checkout, orphan 감지)
- commands/harness-parallel.md: 완전 구현 (7단계 흐름, Agent Teams/batch/배경 에이전트 전략 선택)
- commands/harness-cost.md: 완전 구현 (7단계 흐름, 비용 분석 + 모델 라우팅 + 일일 한도 + effort)
- tests/test-orchestrator.sh: 101개 테스트 전부 PASS
- tests/ 총 15개 스위트, 447개 테스트 전부 PASS

## Phase 10 산출물
- automation/auto-mode-generator.py: Auto Mode 프로파일 생성기 (6개 프로젝트 유형별 environment/allow/soft_deny, 기존 설정 병합, --dry-run)
- automation/auto-mode-validator.sh: Auto Mode 검증기 (3개 서브커맨드: validate/check-defaults/compare, 8단계 검증, claude auto-mode critique 래핑)
- automation/permission-denied-analyzer.py: 거부 패턴 분석기 (Top-10 차단 패턴, 추세 분석, --suggest 규칙 변경 제안)
- automation/schedule-generator.py: 스케줄링 프리셋 생성기 (6개 유형별 /loop 프리셋, Desktop Tasks, 비용 예측, 의사결정 트리)
- automation/remote-advisor.md: Remote Control 가이드 프롬프트 (5개 규칙 섹션, $CLAUDE_CODE_REMOTE 훅 패턴)
- automation/plan-capability-checker.py: 플랜별 기능 감지기 (9개 기능 × 6개 플랜, 자동 감지, --suggest 대안 제시)
- commands/harness-auto-mode.md: 완전 구현 (7단계 흐름, 플랜 체크 + 프로파일 생성 + 검증 + 거부 패턴 분석)
- commands/harness-schedule.md: 완전 구현 (7단계 흐름, 3종 스케줄링 체계 + 비용 예측 + 프리셋 적용)
- commands/harness-remote.md: 완전 구현 (6단계 흐름, Remote Control 가이드 + 조건부 훅 생성)
- tests/test-automation.sh: 107개 테스트 전부 PASS
- tests/ 총 16개 스위트, 554개 테스트 전부 PASS

## 마지막 세션
- 날짜: 2026-04-04
- 작업: Phase 8 + Phase 9 + Phase 10 완료

## Phase 10.5 산출물
- cloud/cloud-tasks-generator.py: Cloud Scheduled Tasks 프리셋 생성기 (6개 유형별 프리셋, cron 검증, 환경 설정 가이드)
- cloud/cloud-tasks-prompt-builder.md: 자기완결적 프롬프트 작성 가이드 (4개 규칙, 구조 템플릿)
- cloud/auto-fix-advisor.md: Cloud Auto-Fix 설정 가이드 (CI 연동, 유형별 권장, 안전장치)
- cloud/github-action-generator.py: claude-code-action YAML 생성기 (4개 프로젝트 유형 템플릿, 3종 트리거)
- cloud/code-review-advisor.md: Code Review 설정 안내 (Team/Enterprise 플랜 체크, 역할 분리, 비용 주의)
- commands/harness-auto-fix.md: 완전 구현 (7단계 흐름, workflow YAML 생성 + 안전장치)
- commands/harness-cloud-schedule.md: 완전 구현 (7단계 흐름, Cloud Tasks 프리셋 + 프롬프트 가이드)
- commands/harness-plan-check.md: 완전 구현 (5단계 흐름, 9기능 × 6플랜 가용성 체크)
- commands/harness-ci-status.md: 완전 구현 (6단계 흐름, CI/CD 5종 탐지 + Claude 연동 확인)
- tests/test-cloud.sh: 122개 테스트 전부 PASS
- tests/ 총 17개 스위트, 676개 테스트 전부 PASS

## Phase 11 산출물
- lifecycle/export.sh: 하네스 설정 내보내기 (7개 컴포넌트 + 프로젝트 파일, --include/--exclude/--dry-run/--json, 메트릭 기록)
- lifecycle/import.sh: 하네스 설정 가져오기 (merge/overwrite 모드, 스냅샷 안전장치, 스키마 호환성 검사, 필터링)
- lifecycle/uninstall.sh: 하네스 제거 (6단계: 스냅샷→대상 목록→수정 파일 감지→승인→제거→보고, --dry-run/--force/--json)
- lifecycle/changelog.sh: 변경 이력 자동 기록 (4개 서브커맨드: record/show/status/clear, 14종 작업 유형, --last/--before/--json)
- commands/harness-export.md: 완전 구현 (7단계 흐름, 컴포넌트 필터링 + 검증 + 이력 기록)
- commands/harness-import.md: 완전 구현 (7단계 흐름, 충돌 감지 + 스냅샷 + merge/overwrite)
- commands/harness-uninstall.md: 완전 구현 (6단계 흐름, 스냅샷 + 대상 목록 + diff + 승인 + 제거)
- commands/harness-migrate.md: 완전 구현 (6단계 흐름, 스키마 버전 비교 + 백업 + 마이그레이션 + 검증)
- tests/test-lifecycle.sh: 89개 테스트 전부 PASS (75개 테스트 그룹)
- lifecycle/sanitize.sh: 내보내기 데이터 민감정보 제거 (시크릿 패턴 탐지 + 경로 익명화 + --check/--dry-run/--json)
- tests/test-integration.sh: 208개 테스트 전부 PASS (95개 테스트 그룹, 16개 통합 영역)
- tests/ 총 19개 스위트, 973개 테스트 전부 PASS

## 최종 점검 보완 (2026-04-04)
- core/security-scanner.py: 보안 정책 스캐너 (인젝션 패턴 + 시크릿 파일 + 권한 감사, --check-patterns/--audit-permissions/--fix-suggestions)
- context/tool-efficiency.py: 도구 사용 효율 분석기 (빈도 + 중복 감지 + 컨텍스트 비용 추정 + 대안 추천)
- orchestrator/runaway-guard.sh: 런어웨이 세션 감지기 (5개 서브커맨드: check/record/reset/status/configure, R04 규칙 구현)
- orchestrator/security-hardening.py: 보안 강화 보고서 (12개 체크 항목 + 점수제 + 4단계 레벨, --generate-hooks/--check-level)
- lifecycle/sanitize.sh: 내보내기 데이터 민감정보 제거 (시크릿 패턴 탐지 + 경로 익명화)
- tests/test-integration.sh Group 16 추가: Spec 파일 트리 완전성 검증 (Tests 91-95)

## 마지막 세션
- 날짜: 2026-04-04
- 작업: 전체 최종 점검 — spec 파일 트리 누락 5개 보완 + 통합 테스트 보강

## 다음 할 일
- Phase 12 (미래): 플러그인 패키징
