---
name: harness-ci-status
description: CI/CD 파이프라인과 Claude 연동 상태를 확인합니다.
disable-model-invocation: true
---

# /harness ci-status

CI/CD 파이프라인 탐지, `claude-code-action` 워크플로우 상태, Cloud Scheduled Tasks 활성화 여부를 한 번에 확인합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness ci-status` 입력
- Auto-Fix 또는 Cloud Tasks 설정 후 연동 상태를 점검할 때
- `/harness ci-status --verbose`로 상세 정보 포함 실행 시

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
```

### 2단계: CI/CD 탐지

다음 경로를 탐색하여 프로젝트의 CI/CD 환경을 감지한다:

```bash
# GitHub Actions
ls .github/workflows/*.yml 2>/dev/null

# GitLab CI
ls .gitlab-ci.yml 2>/dev/null

# CircleCI
ls .circleci/config.yml 2>/dev/null

# Bitbucket Pipelines
ls bitbucket-pipelines.yml 2>/dev/null

# Jenkins
ls Jenkinsfile 2>/dev/null
```

각 CI 플랫폼의 감지 여부와 파일 경로를 기록한다.

### 3단계: claude-code-action 워크플로우 확인

GitHub Actions 워크플로우 파일에서 `claude-code-action` 사용 여부를 확인한다:

```bash
# claude-code-action 사용 워크플로우 탐색
grep -rl "anthropics/claude-code-action" .github/workflows/ 2>/dev/null

# 각 워크플로우 파일에서 설정 항목 추출
# - uses: anthropics/claude-code-action@* 버전
# - 트리거 이벤트 (on: 섹션)
# - 환경 변수 및 시크릿 참조
```

`--verbose` 모드에서는 워크플로우 파일의 전체 트리거 설정과 권한 설정을 출력한다.

### 4단계: Auto-Fix 상태 확인

탐지된 `claude-code-action` 워크플로우를 기반으로 Auto-Fix 활성화 여부를 판단한다:

```
확인 항목:
- 워크플로우 파일 존재 여부
- 트리거: check_suite / pull_request / push 중 무엇이 설정되어 있는가
- 안전장치: auto-merge 조건, 수정 범위 제한 설정 여부
- 시크릿: ANTHROPIC_API_KEY 참조 여부 (값은 확인 불가)
- 상태: 워크플로우 파일이 있으나 disabled 여부 (workflow 파일 내 if 조건 등)
```

### 5단계: Cloud Scheduled Tasks 상태 확인

Cloud Tasks 관련 설정 파일을 탐색하여 활성화 여부를 확인한다:

```bash
# 생성된 프리셋 파일 확인
ls cloud/scheduled-tasks-presets.json 2>/dev/null

# 프리셋 수 및 스케줄 요약 출력
python3 cloud/cloud-tasks-generator.py --status --json 2>/dev/null
```

Cloud Tasks는 `claude.ai` 또는 Desktop에서 관리되므로 로컬에서 직접 실행 여부를 확인할 수 없음을 안내한다. 프리셋 파일 존재 여부로 설정 완료 여부를 간접 확인한다.

### 6단계: 요약 표시

```
=== CI/CD 연동 상태: trading-bot ===

[CI/CD 파이프라인]
  ✓ GitHub Actions  (.github/workflows/ — 4개 워크플로우)
  — GitLab CI       (미감지)
  — CircleCI        (미감지)

[Claude Auto-Fix]
  상태:    활성화됨
  파일:    .github/workflows/claude-auto-fix.yml
  트리거:  check_suite (completed + failure)
  버전:    anthropics/claude-code-action@beta
  시크릿:  ANTHROPIC_API_KEY 참조 확인됨

[Cloud Scheduled Tasks]
  프리셋:  설정됨 (cloud/scheduled-tasks-presets.json)
  프리셋 수: 3개
  등록 상태: claude.ai/code 또는 Desktop에서 직접 확인 필요

[권장 사항]
  ⚠ Auto-Fix 워크플로우에 auto-merge 안전장치 미설정
    → /harness auto-fix --trigger check_suite 재실행 권장
  ℹ Cloud Tasks 실제 활성화 여부는 claude.ai/code에서 확인하세요
    → https://claude.ai/code → Scheduled Tasks

[전체 상태]
  CI/CD 파이프라인: 1종 감지
  Claude 연동: Auto-Fix ✓ | Cloud Tasks 프리셋 ✓
```

`--verbose` 모드에서는 각 워크플로우 파일의 전체 on: 트리거 블록과 permissions 설정을 추가로 출력한다.

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--verbose` | 워크플로우 트리거, 권한 설정 등 상세 정보 추가 출력 |
| `--json` | JSON 형식으로 결과 출력 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| `.github/` 디렉토리 없음 | CI/CD 미설정으로 표시 + `/harness auto-fix`로 설정 안내 |
| `cloud/scheduled-tasks-presets.json` 없음 | Cloud Tasks 미설정으로 표시 + `/harness cloud-schedule`로 설정 안내 |
| `claude-code-action` 워크플로우 없음 | Auto-Fix 미설정으로 표시 + `/harness auto-fix` 실행 권장 |

## 연동 커맨드

- `/harness auto-fix` — Cloud Auto-Fix 워크플로우 신규 설정 또는 재생성
- `/harness cloud-schedule` — Cloud Scheduled Tasks 프리셋 신규 설정
- `/harness plan-check` — 현재 플랜에서 사용 가능한 기능 확인
- `/harness audit` — 현재 하네스 전체 상태 감사
- `/harness learn` — 세션 메트릭 수집 및 하네스 개선 제안
