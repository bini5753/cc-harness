---
name: harness-audit
description: 현재 하네스 상태를 분석하고 갭/보강 사항을 제안합니다. 컨텍스트 효율, Auto Mode 적합성, 스케줄링 기회, 배경 에이전트 활용도를 종합 감사합니다.
---

# /harness audit

하네스 설정 전반을 감사하여 갭, 비효율, 보강 기회를 찾는다.

## 사용법
```
/harness audit [--verbose] [--json]
```

## 인자
- `--verbose`: 각 항목의 세부 사항 출력
- `--json`: JSON 형식으로 결과 출력

## 실행 흐름

### Step 1: 프리플라이트 체크 실행

```bash
PREFLIGHT_RESULT=$(sh checker/preflight.sh "$PROJECT_DIR" --json --no-snapshot)
```

프리플라이트 20개 항목 중 실패/경고 수를 요약한다.

### Step 2: 갭 분석 (Gap Analysis)

프리플라이트 결과를 기반으로 누락된 컴포넌트를 식별한다.

**분석 대상:**

| 컴포넌트 | 검증 방법 | 갭 판정 기준 |
|----------|----------|-------------|
| CLAUDE.md | 파일 존재 + 섹션 수 | 7개 필수 섹션 중 누락 있음 |
| Rules | .claude/rules/ 파일 수 | 프로젝트 유형에 비해 규칙 부족 |
| Hooks | settings.json hooks 수 | 필수 훅(SessionStart, Stop, PreToolUse) 중 누락 |
| Commands | .claude/commands/ 수 | 프로젝트 유형별 권장 수 대비 부족 |
| Agents | .claude/agents/ 수 | complexity=high인데 에이전트 0개 |
| Permissions | allow/deny 규칙 수 | deny 규칙 3개 미만 |
| Guardrails | 레지스트리 규칙 수 | 유형별 규칙 0개 |
| Session Bridge | SESSION-HANDOFF.md 존재 | 없음 (세션 간 상태 전달 불가) |

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  갭 분석
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  CLAUDE.md       ✅ 7/7 섹션
  Rules           ⚠️ 0개 — 2개 이상 권장
  Hooks           ✅ 10개 설정됨
  Commands        ✅ 8개 (유형 권장: 6+)
  Agents          ⚠️ 0개 — complexity=high → 에이전트 추천
  Permissions     ✅ allow 3 / deny 5
  Guardrails      ⚠️ 유형별 규칙 0개
  Session Bridge  ✅ SESSION-HANDOFF.md 존재
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 3: 컨텍스트 효율 분석

```bash
python3 core/context-budget.py \
  --context-window 1000000 \
  --claude-md-tokens $CLAUDE_MD_TOKENS \
  --rules-tokens $RULES_TOKENS \
  --mcp-tokens $MCP_TOKENS \
  --skill-desc-tokens $SKILL_DESC_TOKENS
```

**분석 항목:**
- CLAUDE.md + rules 합산 비율 (목표: 5% 이하)
- MCP 스키마 비율 (목표: 5% 이하)
- 하네스 자체 비율 (목표: 3% 이하)
- 전체 상시 점유율 (목표: 10% 이하)
- 작업 가용 토큰 비율

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  컨텍스트 효율
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  CLAUDE.md + rules     3.2%  ✅ (한도 5%)
  MCP schemas           2.1%  ✅ (한도 5%)
  하네스 자체            1.5%  ✅ (한도 3%)
  전체 상시 점유         7.8%  ✅ (한도 10%)
  작업 가용             92.2%
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 4: Auto Mode 적합성 분석

프로젝트 유형별 Auto Mode 적합성을 평가한다.

**평가 기준:**

| 프로젝트 유형 | Auto Mode 적합성 | 근거 |
|-------------|-----------------|------|
| web-frontend | 높음 | 빌드/테스트/린트 반복이 많아 자동 승인 효율적 |
| api-backend | 높음 | 테스트 주도 개발에 자동 승인 유리 |
| data-pipeline-realtime | 보통 | 데이터 파이프라인은 부작용 주의 필요 |
| ml-service | 보통 | 실험 반복에 유리하나 GPU 비용 주의 |
| automation-bot | 낮음 | 외부 API 호출이 많아 수동 확인 권장 |
| content-agent | 낮음 | 콘텐츠 품질 수동 검증 필요 |

**검증 사항:**
1. 현재 플랜이 Auto Mode를 지원하는가 (Team/Enterprise)
2. settings.local.json에 Auto Mode 설정이 있는가
3. environment 설명이 적절한가
4. soft_deny 규칙이 충분한가

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Auto Mode 적합성
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  프로젝트 유형: api-backend
  적합성: 높음
  현재 설정: ✅ settings.local.json 존재
  environment: ✅ 설정됨
  soft_deny: ✅ 3개 규칙
  추천: Auto Mode 활성화 권장
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 5: 스케줄링 기회 분석

프로젝트에서 자동화할 수 있는 반복 작업을 식별한다.

**탐색 기준:**
- 테스트 실행 빈도 → /loop 테스트 워치 추천
- 의존성 업데이트 주기 → Cloud Tasks 보안 감사 추천
- 배포 빈도 → CI/CD 통합 추천
- 데이터 파이프라인 → /loop 파이프라인 모니터링 추천

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  스케줄링 기회
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  1. /loop test-watch 10m   → 테스트 자동 실행 (현재 수동)
  2. Cloud: dep-audit daily → 의존성 보안 감사 (미설정)
  3. Cloud: backup weekly   → 주간 백업 (미설정)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 6: 배경 에이전트 활용도 분석

서브에이전트/배경 에이전트 사용 패턴을 분석한다.

**분석 항목:**
- 에이전트 수 vs 프로젝트 복잡도
- model 라우팅 최적화 (opus → 고비용 작업, haiku → 탐색)
- worktree isolation 활용 여부
- Agent Teams 활용 가능성 (Opus 4.6 필수)

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  배경 에이전트 활용도
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  에이전트 수: 3개
  모델 분포: opus 1 / sonnet 1 / haiku 1  ✅
  isolation: worktree 1개 사용 중
  Agent Teams: ⚠️ 미사용 (Opus 4.6 가능)
  추천: code-reviewer를 배경 에이전트로 분리하면
        메인 세션 컨텍스트 절약 가능
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 7: 종합 보고서 + 보강 제안

모든 분석 결과를 종합하고 우선순위별 보강 사항을 제안한다.

**우선순위 분류:**
- 🔴 Critical: 보안/안정성 문제 (즉시 수정)
- 🟡 Recommended: 효율 개선 (권장)
- 🟢 Optional: 추가 최적화 (선택)

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  보강 제안 (우선순위순)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  🔴 deny 규칙 추가 — 현재 0개, 최소 3개 권장
  🟡 유형별 가드레일 추가 — api-backend 전용 규칙
  🟡 Auto Mode 활성화 고려 — 적합성 높음
  🟢 /loop test-watch 설정 — 테스트 자동 실행
  🟢 code-reviewer 배경 에이전트화
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## 자동 수정 연동

audit 결과에서 자동 수정 가능 항목이 있으면 안내한다:

```
자동 수정 가능: 3건
  sh checker/auto-fix.sh "$PROJECT_DIR"
  또는 --dry-run으로 미리보기
```

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | "/harness init 먼저 실행하세요" 안내 |
| settings.json 파싱 실패 | JSON 문법 오류 위치 표시 |
| 프로파일 없음 | 프로파일링부터 재실행 안내 |
| jq 미설치 | 설치 안내 메시지 |
