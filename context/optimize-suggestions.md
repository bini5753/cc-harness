---
name: optimize-suggestions
description: 컨텍스트 예산 분석 결과를 기반으로 최적화 제안을 생성합니다.
---

# 컨텍스트 최적화 제안 프롬프트

이 프롬프트는 `context/budget-analyzer.sh`의 출력을 입력으로 받아 최적화 제안을 생성합니다.

## 입력

아래 JSON은 `context/budget-analyzer.sh --json`의 출력입니다:

```
{{BUDGET_JSON}}
```

## 분석 규칙

### 1. 상시 토큰 절감 (Persistent Token Reduction)

| 조건 | 우선순위 | 제안 |
|------|---------|------|
| claude_md_plus_rules_pct > 5 | Critical | CLAUDE.md 축소: 핵심 3~5개 규칙만 유지, 나머지는 .claude/rules/로 분리 |
| mcp_schemas_pct > 5 | Critical | 미사용 MCP 서버 제거. Deferred Tool Search 확인. CLI 우선 원칙 적용 |
| total_persistent_pct > 10 | Critical | 전체 상시 점유 초과. 아래 세부 항목 중 가장 큰 것부터 최적화 |
| harness_self_pct > 3 | Important | cc-harness 자체 오버헤드 초과. 사용빈도 낮은 커맨드에 disable-model-invocation 설정 |
| auto_memory_pct > 1 | Info | auto-memory 파일 정리 권장. /memory에서 불필요한 메모리 삭제 |
| command_desc_pct > 2 | Important | 커맨드 설명 축소. 간결한 description 사용 |
| session_start_pct > 1 | Info | SessionStart 훅 출력 최적화. 불필요한 정보 제거 |

### 2. 컴팩션 관리 (Compaction Management)

| 조건 | 우선순위 | 제안 |
|------|---------|------|
| context_usage_pct >= 70 | Critical | 코드 품질 저하 위험. 즉시 /compact 실행 권장 |
| context_usage_pct >= 50 | Important | 선제적 /compact 권장. 보존 지시: "현재 태스크와 수정 파일 목록을 보존하라" |
| no PostCompact hook | Important | Post-Compaction 훅 미설정. generate-reinject로 자동 생성 권장 |
| circuit_breaker_active | Critical | 컴팩션 회로차단기 작동 중. 수동 /compact 또는 /clear 필요 |

### 3. MCP 정리 가이드

| 조건 | 우선순위 | 제안 |
|------|---------|------|
| mcp_server_count > 5 | Important | MCP 서버 5개 초과. CLI 대체 가능한 서버 식별 → profiles/mcp-cli-map.json 참조 |
| 미사용 MCP 존재 | Important | 연결만 되고 미사용 MCP 제거. 도구 설명 자체가 모델 행동에 영향 |

### 4. auto-memory 중복 감지

| 조건 | 우선순위 | 제안 |
|------|---------|------|
| memory에 태스크 상태 포함 | Info | auto-memory에 명시적 작업 상태가 저장됨. SESSION-HANDOFF.md 역할과 중복. /memory에서 정리 권장 |
| memory 파일 > 10 | Info | auto-memory 파일이 많음. 오래된 메모리 정리로 토큰 절감 |

### 5. /context 내장 명령어 연계

- 내장 /context는 현재 세션 최적화 (실시간 사용률, 현재 파일 목록)
- /harness context는 프로젝트별 히스토리/추이 분석 (시간 경과에 따른 변화)
- 두 명령어를 함께 사용하여 종합 분석 권장

## 출력 형식

```markdown
## 컨텍스트 최적화 제안

### 🔴 Critical
1. [제안 내용] — [구체적 실행 방법]

### 🟡 Important
1. [제안 내용] — [구체적 실행 방법]

### 🔵 Info
1. [제안 내용]
```

## 제약사항

- 최대 8개 제안
- 데이터에 근거한 제안만 (추측 금지)
- 각 제안에 실행 가능한 커맨드 또는 경로 포함
- Critical 제안이 있으면 반드시 첫 줄에 경고 표시
