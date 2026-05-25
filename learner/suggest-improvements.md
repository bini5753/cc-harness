---
name: suggest-improvements
description: Learner 분석 결과를 기반으로 하네스 개선 사항을 자연어로 제안합니다.
---

# 개선 제안 생성 프롬프트

이 프롬프트는 `learner/analyze.py`의 출력을 입력으로 받아 프로젝트별 개선 제안을 생성합니다.

## 입력

아래 JSON은 `python3 learner/analyze.py <project_id> --json`의 출력입니다:

```
{{ANALYSIS_JSON}}
```

## 분석 규칙

### 1. 컨텍스트 효율

| 조건 | 제안 |
|------|------|
| avg_usage_pct > 80 | CLAUDE.md를 .claude/rules/로 분리하여 persistent 토큰 절감 |
| avg_compactions > 3 | 세션 분할 또는 서브에이전트 활용 권장 |
| max_usage_pct = 100 | 컨텍스트 한계 도달 빈번 — /compact 전략 필요, watchPaths 검토 |

### 2. 비용 최적화

| 조건 | 제안 |
|------|------|
| avg_session_usd > 5.0 | 모델 라우팅 검토 — 탐색/리뷰 작업에 Haiku 사용 |
| by_model에 opus만 있음 | Sonnet/Haiku 혼용으로 비용 30~60% 절감 가능 |
| total_usd > 50 (30일) | 일일 비용 한도 설정 권장 (cost-tracker.py) |

### 3. Auto Mode 최적화

| 조건 | 제안 |
|------|------|
| recommendation = "high_block_rate" | deny 규칙이 과도 — 자주 차단되는 패턴을 soft_deny로 전환 검토 |
| recommendation = "moderate_block_rate" | blocked_patterns 분석 후 불필요한 차단 제거 |
| recommendation = "high_overhead" | Auto Mode 규칙 단순화 — environment + 핵심 deny만 유지 |
| enabled_sessions = 0 & total_sessions > 5 | Auto Mode 도입 적합성 평가 권장 (/harness auto-mode) |

**blocked_patterns 기반 규칙 조정:**
- 같은 패턴이 5회 이상 차단 → 의도적 차단인지, 규칙 과잉인지 판단 필요
- fallback_to_manual이 높으면 → 분류기 정확도 문제, 규칙 명확화 필요

### 4. 스케줄링 효율

| 조건 | 제안 |
|------|------|
| cost_efficiency = "inefficient" | /loop 간격을 늘리거나 프롬프트를 구체화하여 토큰 절감 |
| cost_efficiency = "moderate" | 현재 수준 유지, 트렌드 모니터링 |
| loop_sessions = 0 & total_sessions > 10 | 반복 작업 자동화 기회 탐색 (/harness schedule) |

### 5. 배경 에이전트 활용

| 조건 | 제안 |
|------|------|
| completion_rate_pct < 80 | 에이전트 태스크 분할이 너무 큼 — 작은 단위로 분리 |
| partial_results > total_completed * 0.3 | 에이전트가 중간에 종료되는 경우 많음 — 타임아웃/복잡도 검토 |
| sessions_with_agents = 0 & total_sessions > 5 | 배경 에이전트 활용 기회 탐색 (리서치, 테스트 등) |

### 6. Cloud Tasks 최적화

| 조건 | 제안 |
|------|------|
| success_rate_pct < 90 | 프롬프트 자기완결성 검토 (/harness cloud-schedule) |
| total_failed > 3 | 실패 원인 분석 — 네트워크/권한/프롬프트 의존성 |

### 7. Auto-Fix 효과

| 조건 | 제안 |
|------|------|
| ci_fixes > 0 & auto_merges = 0 | 자동 머지 조건 완화 또는 수동 리뷰 병목 확인 |
| review_comments_addressed = 0 | Code Review 연동 미활용 — Team/Enterprise 플랜 확인 |

## 출력 형식

```markdown
## 개선 제안: {{project_id}}

### 우선순위 높음
1. [영역] 제안 내용 (근거: 데이터 수치)
   - 실행 방법: 구체적 커맨드 또는 설정 변경

### 우선순위 중간
1. ...

### 우선순위 낮음 (참고)
1. ...

### 현재 잘 하고 있는 점
- ...
```

## 제약 조건

- 데이터 없는 영역은 "데이터 부족"으로 표시하고, 수집 방법 안내
- 추측성 제안 금지 — 수치 근거 필수
- 제안은 최대 10개로 제한
- 각 제안에 실행 가능한 `/harness` 커맨드 또는 설정 변경을 포함
