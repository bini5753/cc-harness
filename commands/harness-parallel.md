---
name: harness-parallel
description: Agent Teams 또는 /batch 기반 병렬 실행 계획을 구성합니다.
disable-model-invocation: true
---

# /harness parallel

병렬 실행 전략을 분석하고 Agent Teams / /batch / 배경 에이전트 설정을 자동 구성합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness parallel` 입력
- 병렬 실행이 필요한 대규모 작업 시작 전
- `/harness parallel --strategy <전략>`으로 특정 전략 명시 실행

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
```

### 2단계: 병렬 전략 추천

```bash
sh orchestrator/parallel-planner.sh recommend "$PROJECT_ID" --json
```

**추천 기준:**
| 요인 | 설명 |
|------|------|
| 작업 독립성 | 공유 상태 없이 분리 가능한지 |
| 컨텍스트 크기 | 작업당 예상 토큰 수 |
| 비용 민감도 | Opus 사용 비율 예상치 |
| 결과 집계 필요성 | 최종 결과를 하나로 합쳐야 하는지 |

**추천 결과:** `agent-teams` / `batch` / `background` 중 하나

### 3단계: 전략별 계획 수립

추천 전략(또는 `--strategy`로 지정된 전략)에 따라 분기:

**Agent Teams 선택 시:**
```bash
sh orchestrator/parallel-planner.sh plan-teams "$PROJECT_ID" --count "$COUNT" --json
```
- 오케스트레이터 + 워커 에이전트 역할 정의
- 각 워커의 책임 범위 및 컨텍스트 할당
- 에이전트 간 통신 프로토콜 설정

**배치(/batch) 선택 시:**
```bash
sh orchestrator/parallel-planner.sh plan-batch "$PROJECT_ID" --count "$COUNT" --json
```
- /batch 커맨드 시퀀스 구성
- 각 배치 항목의 독립성 검증
- 결과 취합 방식 정의

**배경 에이전트 선택 시:**
```bash
sh orchestrator/parallel-planner.sh plan-background "$PROJECT_ID" --count "$COUNT" --json
```
- 배경 에이전트 작업 목록 생성
- 폴링 주기 및 완료 감지 로직 설정
- 부분 결과 처리 전략 정의

### 4단계: 워크트리 설정 (Agent Teams 전략일 때)

```bash
sh orchestrator/worktree-manager.sh setup-agents "$PROJECT_ID" --count "$COUNT" --json
```

- 에이전트별 격리된 git worktree 생성
- 각 worktree에 공통 설정 복사
- 워크트리 경로 레지스트리에 등록

### 5단계: 비용 추정

```bash
sh orchestrator/parallel-planner.sh estimate-cost "$PROJECT_ID" --strategy "$STRATEGY" --count "$COUNT" --json
```

**추정 항목:**
| 항목 | 설명 |
|------|------|
| 병렬 오버헤드 | 오케스트레이션 토큰 추가 비용 |
| 모델 라우팅 | 각 에이전트에 할당될 모델 예상치 |
| 예상 총 비용 | 전략별 비용 비교 |
| 순차 대비 효율 | 병렬화로 절감되는 시간 및 비용 |

### 6단계: 에이전트 정의 생성

계획 결과를 바탕으로 AGENTS.md 호환 에이전트 정의를 생성합니다.

```
# 생성 결과 예시 (AGENTS.md 형식)
## orchestrator
역할: 전체 작업 분배 및 결과 취합
모델: claude-sonnet-4-6
컨텍스트 할당: 200K 토큰

## worker-1
역할: [작업 A 담당]
모델: claude-haiku-3
컨텍스트 할당: 100K 토큰

## worker-2
역할: [작업 B 담당]
모델: claude-haiku-3
컨텍스트 할당: 100K 토큰
```

### 7단계: 요약 및 다음 단계 안내

```
=== 병렬 실행 계획: trading-bot ===

[전략]
  추천: agent-teams  |  에이전트 수: 3
  오케스트레이터: 1  |  워커: 2

[비용 추정]
  순차 예상: $4.20  |  병렬 예상: $2.80
  절감: ~33%  |  병렬 오버헤드: $0.30

[워크트리]
  설정 완료: .worktrees/agent-1, .worktrees/agent-2
  공통 설정 복사: 완료

[에이전트 정의]
  AGENTS.md 생성: .claude/AGENTS.md
  워커 역할 수: 2

[다음 단계]
  1. .claude/AGENTS.md 검토 후 역할 조정
  2. /harness audit으로 환경 검증
  3. Agent Teams 시작: /agent-teams start
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--strategy <전략>` | 전략 명시 (`agent-teams` / `batch` / `background`) |
| `--count <N>` | 병렬 에이전트/배치 수 (기본: 자동 결정) |
| `--json` | JSON 출력 |
| `--dry-run` | 실제 설정 변경 없이 계획만 표시 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| 워크트리 생성 실패 | git worktree 지원 여부 확인 + 수동 설정 안내 |
| 전략 추천 실패 | 기본값 `batch`로 폴백 + 경고 표시 |
| 비용 추정 데이터 없음 | 히스토리 부족 경고 + 기본 추정값 사용 |
| --count가 허용 범위 초과 | 최대값(10)으로 클램핑 + 경고 |

## 연동 커맨드

- `/harness audit` — 병렬 실행 전 환경 상태 검증
- `/harness cost` — 병렬 전략별 비용 상세 분석
- `/harness learn` — 병렬 실행 세션 메트릭 수집
- `/harness propagate` — 에이전트 설정을 전체 환경에 전파
- `/harness rollback` — 워크트리 설정 원복

## Agent Teams vs /batch vs 배경 에이전트 선택 기준

| 기준 | Agent Teams | /batch | 배경 에이전트 |
|------|-------------|--------|---------------|
| **작업 특성** | 동적 협업 필요 | 독립적 반복 작업 | 장시간 단일 작업 |
| **컨텍스트 공유** | 오케스트레이터 통해 공유 | 없음 | 없음 |
| **비용** | 높음 (Opus 오케스트레이터) | 낮음 (병렬 Haiku 가능) | 중간 |
| **결과 취합** | 오케스트레이터가 자동 취합 | 수동 취합 필요 | 폴링으로 감지 |
| **적합 사례** | 코드 리뷰 + 수정 + 테스트 동시 진행 | 100개 파일 일괄 변환 | 빌드/테스트 백그라운드 실행 |
| **격리 수준** | worktree 격리 권장 | 격리 불필요 | 격리 불필요 |
| **Max 20x 지원** | 완전 지원 | 완전 지원 | 완전 지원 |
