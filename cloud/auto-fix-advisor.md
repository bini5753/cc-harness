---
name: auto-fix-advisor
description: Cloud Auto-Fix 설정과 활용 방법을 안내합니다.
---

# Cloud Auto-Fix 설정 가이드

이 프롬프트는 프로젝트 프로파일을 기반으로 Cloud Auto-Fix 설정 방법을 안내합니다.

## 입력

```
{{PROJECT_PROFILE_JSON}}
```

## 규칙

### 1. Auto-Fix 개요

Cloud Auto-Fix는 CI 실패 시 Claude가 자동으로 수정 PR을 생성하는 기능입니다.

| 항목 | 설명 |
|------|------|
| 트리거 | CI 실패, 린트 오류, 타입 체크 실패 |
| 동작 | 오류 분석 → 수정 → `claude/fix-*` 브랜치 → PR 생성 |
| 제한 | 자동 머지 금지, 수정 범위 제한 필수 |

### 2. 설정 방법

**GitHub Actions 연동 (claude-code-action):**

```yaml
# .github/workflows/auto-fix.yml
name: Claude Auto-Fix
on:
  check_suite:
    types: [completed]
jobs:
  fix:
    if: ${{ github.event.check_suite.conclusion == 'failure' }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: anthropics/claude-code-action@v1
        with:
          anthropic_api_key: ${{ secrets.ANTHROPIC_API_KEY }}
          prompt: "CI가 실패했습니다. 오류 로그를 확인하고 수정하세요."
```

**트리거 조건 설정:**
- `check_suite.completed` + `conclusion == 'failure'` — 모든 CI 실패
- `pull_request` + `paths` 필터 — 특정 파일 변경 시만 실행

**자동 수정 범위 제한:**
- 수정 가능 파일: `src/`, `tests/`, `*.config.*`
- 수정 금지 파일: `*.lock`, `.env*`, `secrets/`

### 3. 프로젝트 유형별 권장 설정

| Type | Auto-Fix 대상 | 우선순위 |
|------|-------------|---------|
| api-backend | 테스트 실패, 린트 오류 | 높음 |
| web-frontend | 빌드 오류, 타입 체크 실패 | 높음 |
| data-pipeline-realtime | 데이터 유효성 검사 실패 | 중간 |
| ml-service | 테스트 실패, 의존성 오류 | 중간 |
| automation-bot | 린트 오류, 타입 오류 | 낮음 |
| content-agent | 빌드 오류 | 낮음 |

### 4. 안전장치

모든 Auto-Fix 설정에 아래 안전장치를 포함합니다:

| 안전장치 | 설명 |
|---------|------|
| 자동 머지 금지 | PR 생성 후 반드시 사람이 리뷰 |
| 수정 범위 제한 | 프롬프트에 수정 가능 파일/디렉토리 명시 |
| 최대 재시도 횟수 | 동일 오류 3회 이상 실패 시 이슈 생성 후 중단 |
| 브랜치 접두어 | `claude/fix-*` 형식만 허용 |
| 시크릿 보호 | `.env*`, `secrets/`, `*.key` 수정 금지 |

### 5. 비용 고려사항

Auto-Fix는 CI 실패 시마다 실행되므로 비용이 누적될 수 있습니다:

- 불안정한 테스트(flaky test) → Auto-Fix 반복 실행 위험
- 프롬프트 토큰: 오류 로그 + 코드 컨텍스트 = 5,000~15,000 토큰/회
- 권장: 하루 최대 실행 횟수 제한 (`concurrency` 설정 활용)

## 출력 형식

입력받은 프로파일 JSON의 `project_type` 필드를 기반으로:

```markdown
## Auto-Fix 설정 권장사항: {project_type}

### 권장 트리거
- [트리거 조건]

### 권장 수정 범위
- 수정 가능: [파일/디렉토리 목록]
- 수정 금지: [파일/디렉토리 목록]

### 워크플로우 파일 위치
- .github/workflows/auto-fix.yml

### 주의사항
- [프로젝트 유형별 특이사항]
```

## 제약사항

- Auto-Fix는 GitHub Actions 또는 GitLab CI 환경에서만 동작
- 자동 머지 설정 절대 금지
- 프롬프트에 수정 범위를 항상 명시
- 동일 오류 반복 시 무한 루프 방지 로직 포함
