---
name: harness-auto-fix
description: Cloud Auto-Fix를 설정하고 claude-code-action 워크플로우를 생성합니다.
disable-model-invocation: true
---

# /harness auto-fix

CI/CD 파이프라인에 Cloud Auto-Fix를 연동하는 `claude-code-action` 워크플로우를 생성하고 적용합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness auto-fix` 입력
- GitHub Actions 또는 GitLab CI 연동이 필요할 때
- `/harness auto-fix --dry-run`으로 미리보기 실행

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
4. package.json, pyproject.toml, go.mod 등으로 프로젝트 타입($TYPE) 감지
```

### 2단계: 플랜 기능 확인

```
Cloud Auto-Fix는 모든 플랜에서 사용 가능하다:
- Free / Pro / Team / Business / Enterprise: 모두 지원
- 플랜 제한 없음, GitHub App 권한만 필요

참고: 기능 가용 여부 전체 확인은 /harness plan-check 참조
```

### 3단계: CI/CD 탐지

다음 경로를 순서대로 탐색하여 CI/CD 환경을 감지한다:

```bash
# GitHub Actions
ls .github/workflows/*.yml 2>/dev/null

# GitLab CI
ls .gitlab-ci.yml 2>/dev/null

# CircleCI
ls .circleci/config.yml 2>/dev/null

# Bitbucket Pipelines
ls bitbucket-pipelines.yml 2>/dev/null
```

감지 결과를 출력하고 지원되는 플랫폼 여부를 확인한다. 현재 `claude-code-action`은 **GitHub Actions** 기반이며 GitLab/CircleCI는 커스텀 래퍼가 필요하다.

### 4단계: 워크플로우 생성

```bash
python3 cloud/github-action-generator.py \
  --project-type $TYPE \
  --trigger $TRIGGER \
  --output .github/workflows/claude-auto-fix.yml
```

생성 항목:
| 항목 | 내용 |
|------|------|
| 워크플로우 파일 | `.github/workflows/claude-auto-fix.yml` |
| 트리거 이벤트 | `check_suite` / `pull_request` / `push` (옵션으로 선택) |
| 사용 액션 | `anthropics/claude-code-action@beta` |
| 권한 설정 | `contents: write`, `pull-requests: write`, `checks: read` |
| 시크릿 참조 | `ANTHROPIC_API_KEY`, `GITHUB_TOKEN` |

### 5단계: Auto-Fix 설정 구성

프로파일을 `cloud/auto-fix-advisor.md`에 주입하여 Auto-Fix 동작을 구성한다:

```bash
# 프로파일에서 Auto-Fix 설정 추출
python3 cloud/profile-injector.py \
  --profile .claude/harness-profile.json \
  --template cloud/auto-fix-advisor.md \
  --output .github/claude-auto-fix-config.md
```

설정 항목:
- **안전장치**: 테스트 실패 시 자동 수정 범위 제한
- **자동 머지 조건**: CI 전체 통과 + 리뷰어 없음 시만 허용
- **수정 범위**: lint 오류, 타입 오류, 단순 빌드 오류에만 적용
- **알림**: PR 코멘트로 수정 내역 요약 게시

### 6단계: 파일 적용

`--dry-run` 없이 실행 시 실제 파일을 작성한다:

```bash
# dry-run: 미리보기만 출력
/harness auto-fix --dry-run

# 실제 적용
# .github/workflows/claude-auto-fix.yml 작성
# .github/claude-auto-fix-config.md 작성 (프로파일 기반 설정)
```

```
[미리보기 - --dry-run 모드]
생성될 파일:
  .github/workflows/claude-auto-fix.yml  (142 lines)
  .github/claude-auto-fix-config.md      (38 lines)

트리거: check_suite (completed)
액션: anthropics/claude-code-action@beta
필요 시크릿: ANTHROPIC_API_KEY

실제 적용하려면 --dry-run 없이 재실행하세요.
```

`--output <path>` 지정 시 해당 경로에 워크플로우 파일을 저장한다.

### 7단계: 요약 표시

```
=== Auto-Fix 설정 완료: trading-bot ===

[워크플로우]
  파일:    .github/workflows/claude-auto-fix.yml
  트리거:  check_suite (completed + failure)
  액션:    anthropics/claude-code-action@beta

[안전장치]
  자동 수정 범위: lint, type, build 오류만
  자동 머지:     CI 전체 통과 + 무리뷰어 PR만
  알림:          PR 코멘트로 수정 내역 게시

[다음 단계]
  1. GitHub → Settings → Secrets에 ANTHROPIC_API_KEY 추가
  2. GitHub App 설치: https://github.com/apps/claude
  3. PR을 열거나 push하여 Auto-Fix 동작 확인
  4. /harness ci-status 로 연동 상태 점검
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--trigger <이벤트>` | 워크플로우 트리거 선택: `check_suite`(기본) / `pull_request` / `push` |
| `--dry-run` | 파일을 실제로 쓰지 않고 생성될 내용만 미리보기 |
| `--output <경로>` | 워크플로우 파일 출력 경로 (기본: `.github/workflows/claude-auto-fix.yml`) |
| `--json` | JSON 형식으로 결과 출력 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| `.github/` 디렉토리 없음 | 자동 생성 여부를 묻고, 거부 시 `--output`으로 경로 지정 안내 |
| `github-action-generator.py` 실패 | 오류 메시지 출력 + 수동 워크플로우 작성 방법 안내 링크 제공 |
| 기존 워크플로우 충돌 | 덮어쓰기 여부 확인 메시지 출력, `--dry-run`으로 차이 확인 권장 |
| GitHub Actions 미지원 플랫폼 | 감지된 CI 플랫폼 명시 + GitLab/CircleCI 커스텀 래퍼 작성 안내 |

## 연동 커맨드

- `/harness ci-status` — CI/CD 연동 상태 및 Auto-Fix 활성화 여부 확인
- `/harness plan-check` — 플랜별 Cloud Auto-Fix 기능 가용 여부 확인
- `/harness cloud-schedule` — Cloud Scheduled Tasks 추가 설정
- `/harness audit` — 현재 하네스 전체 상태 감사
- `/harness learn` — 세션 메트릭 수집 및 하네스 개선 제안
