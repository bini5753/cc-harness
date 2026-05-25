---
name: harness-cost
description: 프로젝트별 토큰 사용량과 비용을 분석합니다.
disable-model-invocation: true
---

# /harness cost

프로젝트 비용 분석 → 모델 라우팅 최적화 → 일일 한도 관리를 수행합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness cost` 입력
- 비용 초과 경고 훅에서 자동 호출
- `/harness cost --set-limit <usd>`로 일일 한도 설정

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. 레지스트리에 해당 프로젝트가 없으면 새로 등록
```

### 2단계: 비용 분석

```bash
sh orchestrator/cost-manager.sh analyze "$PROJECT_ID" --days "$DAYS" --json
```

**분석 항목:**
| 카테고리 | 필드 |
|----------|------|
| 기간 합계 | total_usd, session_count, avg_usd_per_session |
| 토큰 분류 | input_tokens, output_tokens, cache_read_tokens, cache_write_tokens |
| 모델별 분포 | opus_pct, sonnet_pct, haiku_pct, 각 모델 비용 |
| 일별 추이 | daily_usd[], peak_day, lowest_day |
| 캐시 효율 | cache_hit_rate, cache_savings_usd |

### 3단계: 모델 라우팅 분석

```bash
sh orchestrator/cost-manager.sh routing "$PROJECT_ID" --json
```

**라우팅 분석 영역:**
1. **현재 라우팅 규칙** — 프로파일 설정 기준 모델 할당 현황
2. **실제 사용 분포** — 실측 모델별 사용 비율
3. **최적 라우팅 제안** — 작업 유형별 권장 모델
4. **과도한 Opus 사용** — Sonnet/Haiku로 대체 가능한 작업 탐지

### 4단계: 일일 한도 확인

```bash
sh orchestrator/cost-manager.sh daily-check "$PROJECT_ID" --json
```

- 오늘 누적 비용 조회
- 설정된 일일 한도와 비교
- 한도 초과 시 경고 레벨 결정 (`ok` / `warning` / `critical`)
- `--set-limit <usd>` 플래그 있으면 한도를 레지스트리에 저장

### 5단계: 노력 등급 추천

```bash
sh orchestrator/cost-manager.sh effort-recommend "$PROJECT_ID" --json
```

**추천 항목:**
| 항목 | 설명 |
|------|------|
| 현재 등급 | `low` / `medium` / `high` / `very_high` |
| 권장 등급 | 비용 추이와 예산 기준 권장값 |
| 컨텍스트 전략 | 컴팩션 빈도 조정 권장 |
| 캐시 활용도 | 캐시 적중률 개선 기회 |

### 6단계: 절감 제안 도출

분석 결과를 바탕으로 구체적 절감 방안을 생성합니다.

**제안 우선순위 분류:**
- **높음**: Opus 비율 > 50% (Sonnet 전환 권장), 캐시 적중률 < 30%, 일일 한도 80% 초과
- **중간**: 세션 평균 비용 기준치 초과, /loop 반복 비효율, 배경 에이전트 완료율 낮음
- **낮음**: 캐시 쓰기 최적화 기회, 분석 기간 연장으로 추이 파악 권장

### 7단계: 요약 표시

```
=== 비용 분석 보고서: trading-bot (30일, 15개 세션) ===

[모델별 비용 분석]
  ┌──────────┬───────────┬──────────┬──────────┐
  │  모델    │  세션 수  │  비용    │  비율    │
  ├──────────┼───────────┼──────────┼──────────┤
  │ opus     │     5     │  $15.20  │   64.9%  │
  │ sonnet   │    10     │   $8.25  │   35.1%  │
  │ haiku    │     0     │   $0.00  │    0.0%  │
  ├──────────┼───────────┼──────────┼──────────┤
  │ 합계     │    15     │  $23.45  │  100.0%  │
  └──────────┴───────────┴──────────┴──────────┘

[추이]
  일 평균: $0.78  |  최고: $3.20 (2026-03-15)
  캐시 절감: $4.10 (전체의 14.9%)

[일일 한도]
  한도: $5.00  |  오늘: $1.20  |  상태: 정상 (24%)

[절감 기회]
  1. [높음] Opus → Sonnet 전환으로 최대 $9.12/월 절감 예상
  2. [중간] 캐시 적중률 개선 여지 있음 (현재 42%, 목표 70%)
  3. [낮음] /loop 실행 간격 조정으로 중복 토큰 감소 가능
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| `--days <N>` | 분석 기간 (기본 30일) |
| `--set-limit <usd>` | 일일 비용 한도 설정 (레지스트리에 저장) |
| `--json` | JSON 출력 |
| `--routing-only` | 모델 라우팅 분석만 실행 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | `/harness init`을 먼저 실행하라고 안내 |
| 비용 데이터 없음 | 분석 기간 내 세션 없음 경고 + 기간 단축 제안 |
| cost-manager.sh 실패 | 실패 단계 표시 + 이전 단계까지 결과 출력 |
| --set-limit 음수 또는 0 | 유효하지 않은 한도값 오류 + 올바른 형식 안내 |
| 일일 한도 초과 시 | `critical` 경고 + `/harness audit`으로 상세 확인 안내 |

## 연동 커맨드

- `/harness learn` — 세션 메트릭 수집 (비용 데이터 원천)
- `/harness audit` — 전체 환경 감사 (비용 포함)
- `/harness parallel` — 병렬 전략별 비용 비교
- `/harness propagate` — 라우팅 최적화 제안 적용
- `/harness rollback` — 라우팅 설정 원복

## 모델별 가격 참조

| 모델 | 입력 토큰 | 출력 토큰 | 캐시 읽기 | 캐시 쓰기 |
|------|-----------|-----------|-----------|-----------|
| claude-opus-4-6 | $15.00/MTok | $75.00/MTok | $1.50/MTok | $18.75/MTok |
| claude-sonnet-4-6 | $3.00/MTok | $15.00/MTok | $0.30/MTok | $3.75/MTok |
| claude-haiku-3 | $0.25/MTok | $1.25/MTok | $0.03/MTok | $0.30/MTok |

> MTok = 100만 토큰. 캐시 적중 시 입력 토큰 대비 약 90% 절감.
