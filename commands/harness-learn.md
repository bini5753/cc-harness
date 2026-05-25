---
name: harness-learn
description: 세션 메트릭을 수집하고 분석하여 하네스를 자동 개선합니다.
disable-model-invocation: true
---

# /harness learn

세션 데이터를 수집 → 분석 → 개선 제안 → 프로파일 업데이트를 수행합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness learn` 입력
- Stop 훅에서 자동 호출 (메트릭 수집만)
- `/harness learn --full`로 전체 분석+제안 실행

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
```

### 2단계: 메트릭 수집

```bash
# 세션 데이터가 있으면 (Stop 훅 stdin 또는 파일)
sh learner/collect-metrics.sh "$PROJECT_ID" --session-file "$SESSION_FILE" --json

# 세션 데이터가 없으면 (수동 실행)
# 현재 세션 상태를 /cost, /context에서 수집하여 JSON으로 구성 후 전달
```

**수집 항목:**
| 카테고리 | 필드 |
|----------|------|
| 컨텍스트 | tokens_used, tokens_limit, usage_pct, compactions |
| 비용 | input_tokens, output_tokens, cache_tokens, total_usd, model |
| Auto Mode | enabled, approved, blocked, fallback, overhead, blocked_patterns |
| 스케줄링 | loop_executions, loop_total_tokens, scheduled_tasks_completed |
| 배경 에이전트 | spawned, completed, partial_results |
| Cloud Tasks | active, completed_runs, failed_runs, total_tokens |
| Auto-Fix | prs_watched, ci_fixes_applied, review_comments_addressed, auto_merges |
| 세션 | duration_seconds, tool_calls |

### 3단계: 분석 (--full 또는 명시적 요청 시)

```bash
python3 learner/analyze.py "$PROJECT_ID" --json --days 30
```

**분석 영역:**
1. **컨텍스트 추이** — 사용률, 컴팩션 빈도, 최대치
2. **비용 추이** — 총비용, 세션 평균, 모델별 분포
3. **Auto Mode 패턴** — 차단률, 차단 패턴 Top-10, 오버헤드, 폴백 빈도
4. **스케줄링 효율** — /loop 토큰/실행, 비용 효율 등급
5. **배경 에이전트** — 완료율, 부분 결과 비율
6. **Cloud Tasks** — 성공률, 토큰 사용
7. **Auto-Fix** — CI 수정 건수, 자동 머지 건수

### 4단계: 개선 제안 (--full 또는 명시적 요청 시)

분석 결과를 `learner/suggest-improvements.md` 프롬프트에 주입하여 자연어 개선 제안을 생성합니다.

**제안 우선순위 분류:**
- **높음**: 비용 과다, Auto Mode 차단률 과잉, 컨텍스트 한계 도달
- **중간**: 모델 라우팅 미최적화, /loop 비효율, 배경 에이전트 완료율 낮음
- **낮음**: Auto Mode 미사용 시 도입 평가, 스케줄링 기회

### 5단계: 프로파일 업데이트 제안

```bash
python3 learner/profile-updater.py "$PROJECT_ID" --json --dry-run
```

- 분석 결과를 기반으로 프로파일 변경 제안 생성
- `--dry-run`은 미리보기만, 실제 적용은 사용자 승인 후
- 승인된 제안은 `update-queue/`에 추가 → `/harness propagate`로 전파

### 6단계: 결과 표시

```
=== Learner 보고서: trading-bot (30일, 15개 세션) ===

[컨텍스트]
  평균 사용률: 65%  |  최대: 92%
  컴팩션 합계: 12  |  세션 평균: 0.8

[비용]
  총 비용: $23.45  |  세션 평균: $1.56
  - opus: 5회, $15.20
  - sonnet: 10회, $8.25

[Auto Mode]
  활성 세션: 8  |  차단률: 5.2%
  상태: 정상

[개선 제안]
  1. [비용] Sonnet 비율 증가 권장 (현재 opus 33%)
  2. [컨텍스트] 컴팩션 후 세션 브릿지 검증 추가 권장

[프로파일 업데이트 제안]
  1. cost_estimate.model_routing.exploration → haiku
  총 1개 제안. /harness propagate로 적용 가능.
```

### 7단계: Stop 훅 연동 (자동 수집 모드)

Stop 훅에서 호출될 때는 2단계(메트릭 수집)만 실행하고 종료합니다.

```
# Stop 훅 예시 (.claude/hooks/stop-collect-metrics.sh):
# stdin으로 세션 데이터를 받아 collect-metrics.sh에 전달
cat | sh learner/collect-metrics.sh "$PROJECT_ID"
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | 메트릭 수집만 실행 |
| `--full` | 수집 + 분석 + 제안 전체 실행 |
| `--days <N>` | 분석 기간 (기본 30일) |
| `--json` | JSON 출력 |
| `--apply` | 제안을 update-queue에 즉시 추가 (승인 필요) |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| 메트릭 없음 | 빈 메트릭으로 기록 + "다음 세션에서 재수집" 안내 |
| 세션 데이터 파싱 실패 | 빈 메트릭으로 기록 + 경고 |
| analyze.py 실패 | 수집까지는 정상 완료, 분석 실패 경고 |
| profile-updater.py 실패 | 수집+분석까지 정상 완료, 제안 생성 실패 경고 |

## 연동 커맨드

- `/harness audit` — 현재 상태 감사 (learn은 히스토리 기반)
- `/harness propagate` — learn 제안을 실제 적용
- `/harness rollback` — 잘못된 적용 복원
- `/harness auto-mode` — Auto Mode 상세 설정
- `/harness schedule` — 스케줄링 상세 설정
- `/harness cost` — 비용 상세 분석
