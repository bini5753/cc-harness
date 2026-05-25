---
name: cc-harness
description: Use when setting up, auditing, or optimizing Claude Code project environments — CLAUDE.md, hooks, agents, permissions, guardrails, context budget, cost, Auto Mode, scheduling, CI/CD. Triggered by /harness commands.
---

# cc-harness — 자동 진화형 하네스 관리 시스템

## 실행 방법

사용자가 `/harness <subcommand>` 입력 시 아래 순서로 실행:

1. 의존성 확인: `jq`, `python3` 설치 여부
2. 레지스트리 확인: `~/.claude/harness-registry/schema-version.json` 존재 여부 (init 외 커맨드)
3. 해당 커맨드 프롬프트 파일 로드 후 지시사항 따라 실행

## 커맨드 라우팅

| 서브커맨드 | 프롬프트 파일 | 설명 |
|-----------|-------------|------|
| init | @commands/harness-init.md | 프로파일링 → 하네스 자동 구성 |
| audit | @commands/harness-audit.md | 갭 분석 → 보강 제안 |
| scout | @commands/harness-scout.md | 도구/방법론 탐색 → eval 검증 |
| propagate | @commands/harness-propagate.md | 승인된 업데이트 전파 |
| learn | @commands/harness-learn.md | 세션 메트릭 → 자동 개선 |
| context | @commands/harness-context.md | 컨텍스트 예산 분석/최적화 |
| catchup | @commands/harness-catchup.md | 세션 간 상태 복원 |
| rollback | @commands/harness-rollback.md | 스냅샷 기반 복원 |
| export | @commands/harness-export.md | 설정 내보내기 |
| import | @commands/harness-import.md | 설정 가져오기 |
| parallel | @commands/harness-parallel.md | 병렬 실행 계획 |
| cost | @commands/harness-cost.md | 비용 분석/최적화 |
| ci-setup | @commands/harness-ci-setup.md | CI/CD 구성 |
| auto-mode | @commands/harness-auto-mode.md | Auto Mode 환경 구성 |
| schedule | @commands/harness-schedule.md | /loop + Scheduled Tasks |
| remote | @commands/harness-remote.md | Remote Control 가이드 |
| auto-fix | @commands/harness-auto-fix.md | Cloud Auto-Fix 설정 |
| cloud-schedule | @commands/harness-cloud-schedule.md | Cloud Tasks 프리셋 |
| plan-check | @commands/harness-plan-check.md | 플랜 기능 가용성 확인 |
| ci-status | @commands/harness-ci-status.md | CI/CD 상태 확인 |
| migrate | @commands/harness-migrate.md | 레지스트리 마이그레이션 |
| uninstall | @commands/harness-uninstall.md | cc-harness 제거 |

## 핵심 유틸리티

- `core/registry.sh` — 레지스트리 초기화/읽기/쓰기/잠금/스냅샷
- `core/profiler.sh` — 프로젝트 분석 → 프로파일 JSON
- `core/context-budget.py` — 컨텍스트 예산 계산
- `core/cost-tracker.py` — 모델별 비용 계산
- `checker/preflight.sh` — 20개 항목 프리플라이트 체크

## 외부 연계

- **Superpowers**: 작업 방법론 위임 (TDD, 코드리뷰, 디버깅 — 영역 침범 금지)
- **ai-project-system**: 프로젝트 관리 위임 (init 후 자동 트리거)
- **skill-creator**: Scout 발견 도구 eval 검증
