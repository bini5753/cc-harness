---
name: harness-cloud-schedule
description: Cloud Scheduled Tasks 프리셋을 생성하고 설정 방법을 안내합니다.
disable-model-invocation: true
---

# /harness cloud-schedule

프로젝트 타입에 맞는 Cloud Tasks 프리셋을 생성하고, 스케줄링 설정 방법을 단계별로 안내합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness cloud-schedule` 입력
- Cloud Scheduled Tasks 프리셋을 처음 설정할 때
- `/harness cloud-schedule --count <N>`으로 특정 수의 프리셋 생성 시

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
Cloud Tasks는 모든 플랜에서 사용 가능하다:
- Free / Pro / Team / Business / Enterprise: 모두 지원
- 실행은 claude.ai/code 또는 Claude Desktop App에서 수동 설정
- API 키 및 MCP 커넥터 설정은 사용자 환경에 따라 다름

참고: 기능 가용 여부 전체 확인은 /harness plan-check 참조
```

### 3단계: Cloud Tasks 프리셋 생성

프로젝트 타입을 기반으로 적합한 스케줄 프리셋을 생성한다:

```bash
python3 cloud/cloud-tasks-generator.py \
  --project-type $TYPE \
  --count $COUNT \
  --output cloud/scheduled-tasks-presets.json
```

생성 예시 (Node.js 프로젝트):
| 프리셋 이름 | 스케줄 | 작업 내용 |
|------------|--------|-----------|
| `daily-dep-check` | 매일 09:00 | 의존성 취약점 스캔 + PR 생성 |
| `weekly-refactor` | 매주 월 08:00 | 코드 품질 분석 + 개선 제안 |
| `monthly-cleanup` | 매월 1일 07:00 | 미사용 코드 탐지 + 정리 PR |

`--type <type>` 옵션으로 특정 카테고리만 생성:
- `dependency` — 의존성 관리 작업
- `quality` — 코드 품질 작업
- `security` — 보안 스캔 작업
- `docs` — 문서 자동화 작업

### 4단계: 프롬프트 자급자족 가이드

Cloud Tasks는 대화 없이 단독 실행되므로 프롬프트가 완전 자급자족이어야 한다:

`cloud/cloud-tasks-prompt-builder.md`를 참조하여 각 프리셋의 프롬프트를 검증한다:

```
[프롬프트 자급자족 체크리스트]
✓ 작업 목표가 명확히 서술되어 있는가?
✓ 입력 데이터 경로 또는 조회 방법이 포함되어 있는가?
✓ 출력 형식 (PR, 파일, 코멘트)이 명시되어 있는가?
✓ 실패 시 처리 방법 (스킵, 알림 등)이 포함되어 있는가?
✓ 외부 의존성 (API 키, MCP 툴)이 명시되어 있는가?
```

### 5단계: 환경 설정 안내

Cloud Tasks 실행에 필요한 환경을 안내한다:

```
[필수 환경 변수]
  ANTHROPIC_API_KEY    — Anthropic API 키
  GITHUB_TOKEN         — 저장소 접근 권한 (PR 생성 시 필요)

[저장소 연결]
  claude.ai/code → 프로젝트 설정 → Repository 연결
  또는 Claude Desktop: Settings → Integrations → GitHub

[MCP 커넥터 (선택)]
  filesystem   — 로컬 파일 읽기/쓰기
  github       — GitHub API 직접 접근
  slack        — Slack 알림 전송
  jira         — 티켓 생성/업데이트
```

### 6단계: 설정 명령어 안내

Claude.ai 또는 Desktop App에서 직접 등록하는 방법을 안내한다:

```
[claude.ai/code에서 스케줄 등록]
1. https://claude.ai/code 접속
2. 좌측 메뉴 → Scheduled Tasks → + New Task
3. 생성된 프리셋 파일에서 프롬프트 복사 붙여넣기
4. Cron 식 입력 (예: 0 9 * * 1 = 매주 월요일 09:00)
5. Environment Variables에 ANTHROPIC_API_KEY 등록
6. Save & Enable

[Claude Desktop에서 스케줄 등록]
1. Settings → Cloud Tasks → Add Task
2. 프리셋 프롬프트 붙여넣기 + 스케줄 설정
3. MCP 커넥터 선택 후 저장

[생성된 프리셋 파일 위치]
  cloud/scheduled-tasks-presets.json
```

**3종 스케줄링 방식 비교:**

| 방식 | 실행 환경 | 컨텍스트 | 비용 | 추천 용도 |
|------|-----------|----------|------|-----------|
| `/harness loop` | 로컬 세션 내 반복 | 세션 공유 | 세션 비용 포함 | 개발 중 반복 점검 |
| Cloud Scheduled Tasks | claude.ai 클라우드 | 독립 세션 | 별도 청구 | 정기 자동화 작업 |
| CI/CD (Auto-Fix) | GitHub Actions 등 | PR/커밋 기반 | Actions 분 포함 | 코드 변경 반응형 |

### 7단계: 요약 표시

```
=== Cloud Scheduled Tasks 설정: trading-bot ===

[생성된 프리셋]
  파일: cloud/scheduled-tasks-presets.json
  총 3개 프리셋 생성

  1. daily-dep-check    — 매일 09:00  (의존성 취약점 스캔)
  2. weekly-refactor    — 매주 월 08:00  (코드 품질 분석)
  3. monthly-cleanup    — 매월 1일 07:00  (미사용 코드 정리)

[예상 비용]
  월간 실행 횟수: ~35회
  예상 토큰: ~50K tokens/회
  예상 월 비용: ~$8.75 (sonnet 기준)

[다음 단계]
  1. cloud/scheduled-tasks-presets.json 프리셋 검토
  2. claude.ai/code 또는 Desktop에서 스케줄 등록
  3. ANTHROPIC_API_KEY, GITHUB_TOKEN 환경 변수 설정
  4. /harness ci-status 로 연동 상태 점검
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--count <N>` | 생성할 프리셋 수 (기본: 3) |
| `--type <타입>` | 프리셋 카테고리 필터: `dependency` / `quality` / `security` / `docs` |
| `--json` | JSON 형식으로 결과 출력 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| `cloud-tasks-generator.py` 실패 | 오류 메시지 출력 + 수동 프리셋 작성을 위한 템플릿 파일 경로 안내 |
| `cloud/` 디렉토리 없음 | 자동 생성 후 진행, 실패 시 디렉토리 수동 생성 안내 |
| 알 수 없는 프로젝트 타입 | 범용(generic) 프리셋으로 대체 + 직접 수정 권장 안내 |
| 프리셋 파일 이미 존재 | 덮어쓰기 여부 확인 후 진행 |

## 연동 커맨드

- `/harness ci-status` — CI/CD 및 Cloud Tasks 활성화 상태 확인
- `/harness plan-check` — 플랜별 Cloud Tasks 기능 가용 여부 확인
- `/harness auto-fix` — GitHub Actions Auto-Fix 워크플로우 설정
- `/harness schedule` — 로컬 세션 기반 스케줄링 설정
- `/harness learn` — 세션 메트릭 수집 및 하네스 개선 제안
- `/harness audit` — 현재 하네스 전체 상태 감사
