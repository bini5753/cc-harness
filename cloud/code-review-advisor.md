---
name: code-review-advisor
description: Code Review 기능 설정 안내 (플랜 체크 포함).
---

# Code Review 설정 가이드

이 프롬프트는 프로젝트 프로파일을 기반으로 Code Review 기능 설정 방법을 안내합니다.

## 입력

```
{{PROJECT_PROFILE_JSON}}
```

## 규칙

### 1. 플랜 요구사항

Code Review 기능을 사용하기 전에 반드시 플랜을 확인합니다.

| 조건 | 상태 |
|------|------|
| Team/Enterprise 플랜 | ✅ 사용 가능 |
| Pro/Free 플랜 | ❌ 사용 불가 |
| Zero Data Retention(ZDR) 조직 | ❌ 비활성화됨 |

ZDR 조직에서는 Code Review가 비활성화됩니다. 이 경우 아래 "커스텀 code-reviewer 에이전트" 대안을 사용합니다.

### 2. 역할 분리

두 가지 리뷰 방식은 서로 보완적입니다:

| 방식 | 범위 | 특징 |
|------|------|------|
| Code Review (공식) | PR 수준 자동 리뷰 (GitHub 연동) | 비동기, 외부 트리거, 토큰 비용 높음 |
| 커스텀 code-reviewer 에이전트 | 세션 내 깊은 아키텍처 리뷰 | 동기, 상호작용, 맥락 풍부 |

**권장 조합:**
- PR 기본 리뷰 → Code Review (자동화)
- 아키텍처/설계 리뷰 → 커스텀 에이전트 (심층 분석)

### 3. 비용 주의

Code Review는 토큰 비용이 높다고 보고되고 있습니다:

- 대형 PR (diff 1,000줄 이상): 10,000~30,000 토큰/리뷰
- 빈번한 소형 PR: 누적 비용 주의
- 권장: 중요 PR 또는 일정 규모 이상에만 선택적 적용

비용 절감 전략:
- PR 크기 제한 (예: diff 500줄 이하만 자동 리뷰)
- 특정 파일 경로만 트리거 (예: `src/` 변경 시만)
- 수동 트리거 옵션 활용 (`/review` 코멘트로 요청)

### 4. 설정 단계

1. **조직 관리자가 Claude 앱 설치**
   - GitHub App: `Settings → GitHub Apps → Anthropic Claude → Install`
   - 리포지토리 접근 권한 부여

2. **리뷰 트리거 설정**
   - 자동 트리거: PR 오픈/업데이트 시 자동 리뷰
   - 수동 트리거: PR 코멘트 `/review` 입력 시 실행
   - 권장: 중요 브랜치(`main`, `release/*`) PR에만 자동 트리거

3. **리뷰 초점 설정**

   | 초점 | 설명 |
   |------|------|
   | 보안 | SQL Injection, XSS, 인증 취약점 |
   | 성능 | N+1 쿼리, 불필요한 연산, 메모리 누수 |
   | 아키텍처 | 의존성 방향, 레이어 분리, 결합도 |
   | 코드 품질 | 복잡도, 가독성, 중복 코드 |

4. **커스텀 리뷰어 에이전트 설정 (ZDR/Pro 플랜 대안)**

   ```markdown
   # .claude/agents/code-reviewer.md
   ---
   name: code-reviewer
   description: 아키텍처 수준 코드 리뷰 에이전트
   ---
   변경된 파일을 분석하고 아키텍처, 보안, 성능 관점에서 리뷰합니다.
   ```

### 5. 프로젝트 유형별 권장 리뷰 초점

입력받은 프로파일의 `project_type`에 따라 아래 초점을 우선합니다:

| project_type | 우선 리뷰 초점 |
|-------------|--------------|
| api-backend | 보안 > 성능 > 아키텍처 |
| web-frontend | 성능 > 접근성 > 보안 |
| data-pipeline-realtime | 성능 > 데이터 유효성 > 오류 처리 |
| ml-service | 재현성 > 성능 > 코드 품질 |
| automation-bot | 보안 > 오류 처리 > 멱등성 |
| content-agent | 오류 처리 > 출력 품질 > 보안 |

## 출력 형식

```markdown
## Code Review 설정 권장사항: {project_type}

### 플랜 체크
- 현재 플랜: {plan} → {사용 가능 여부}

### 권장 설정
- 트리거: [자동/수동/혼합]
- 리뷰 초점: [우선순위 순]
- 비용 예상: [규모별 토큰 추정]

### 커스텀 에이전트 대안
- 위치: .claude/agents/code-reviewer.md
- 용도: 세션 내 심층 아키텍처 리뷰
```

## 제약사항

- ZDR 조직 또는 Free/Pro 플랜에서는 Code Review 사용 불가 — 커스텀 에이전트로 대체
- 자동 머지와 Code Review 동시 사용 금지 (리뷰 전 머지 위험)
- 토큰 비용 모니터링 필수 — 예산 초과 시 수동 트리거로 전환
- 리뷰 결과는 참고용 — 최종 판단은 사람이 수행
