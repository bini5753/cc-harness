---
name: harness-scout
description: 새 도구/방법론을 탐색하고 eval 검증하여 보고서를 생성합니다. 스캔 → 패턴 분석 → 평가 → 보고서 순으로 실행합니다.
---

# /harness scout

프로젝트 스택에 맞는 새 도구, MCP 서버, 워크플로우, 보안 업데이트를 탐색하고 평가한다.
발견된 항목은 5축 평가(호환성/가치/비용/위험/성숙도)를 거쳐 권고 등급으로 분류된다.

## 사용법
```
/harness scout [--verbose] [--json] [--source <id>] [--quick]
```

## 인자
- `--verbose`: 각 평가의 세부 점수 출력
- `--json`: JSON 형식으로 결과 출력
- `--source <id>`: 특정 소스만 스캔 (예: `npm_registry`, `mcp_servers`)
- `--quick`: 캐시된 결과 재사용 + 빠른 스캔

## 탐색 소스

| 소스 ID | 이름 | 대상 언어 | 탐색 내용 |
|---------|------|----------|-----------|
| npm_registry | npm Registry | JS/TS | 패키지 업데이트 + 보안 감사 |
| pip_registry | PyPI Registry | Python | 패키지 업데이트 + pip-audit |
| cargo_registry | crates.io | Rust | 크레이트 업데이트 + cargo audit |
| go_modules | Go Modules | Go | 모듈 업데이트 |
| mcp_servers | MCP Ecosystem | 전체 | 프로젝트에 유용한 MCP 서버 |
| cli_tools | CLI Tools | 전체 | 린터/포매터/테스트 도구 |
| claude_powerup | /powerup 레슨 | 전체 | Claude Code 기능 학습 기회 |
| code_review | Code Review | 전체 | PR 자동 리뷰 (Team/Enterprise) |
| github_actions | GitHub Actions | 전체 | claude-code-action CI/CD |
| anthropic_docs | 공식 문서 | 전체 | 새 기능/모범 사례 |

## 실행 흐름

### Step 1: 프로젝트 분석

현재 프로젝트의 언어와 스택을 파악한다.

```bash
# current-stack.json이 있으면 사용, 없으면 파일 시그니처로 판별
LANGUAGE=$(detect_language)
PROJECT_TYPE=$(detect_project_type)
```

### Step 2: 소스 스캔

`sources.json`에 정의된 소스 중 프로젝트 언어에 해당하는 것만 스캔한다.

```bash
SCAN_RESULT=$(sh scout/scan.sh "$PROJECT_DIR" --json)
```

**스캔 동작:**
- 각 소스의 `check_method`를 실행하여 발견 항목 수집
- 24시간 캐시 적용 (중복 스캔 방지)
- `--quick` 모드: 캐시만 확인, 신규 스캔 생략
- `--source <id>`: 지정 소스만 스캔

**발견 항목 유형:**
| 유형 | 예시 |
|------|------|
| outdated_deps | npm 패키지 5개 업데이트 가능 |
| security_audit | 보안 취약점 2개 (high) |
| tool_suggestion | MCP 서버 추천, CLI 도구 추천 |
| learning_opportunity | /powerup 레슨 추천 |
| platform_feature | Code Review 기능 활용 가능 |
| ci_suggestion | GitHub Actions 미설정 |

### Step 3: 패턴 분석

프로젝트 코드/설정 패턴을 분석하여 추가 도구 추천을 매칭한다.

```bash
PATTERN_RESULT=$(python3 scout/pattern-detector.py "$PROJECT_DIR" --json)
```

**분석 패턴:**
| 패턴 | 감지 조건 | 추천 |
|------|----------|------|
| 테스트 미설정 | 테스트 프레임워크/디렉토리 없음 | vitest/pytest + TDD 스킬 |
| 린터 미설정 | 린터/포매터 설정 없음 | eslint+prettier/ruff |
| CI/CD 미설정 | 워크플로우 파일 없음 | claude-code-action |
| 대규모 코드베이스 | 소스 500+ 파일 | 병렬 에이전트 + worktree |
| 데이터베이스 사용 | SQL/ORM 파일 존재 | DB MCP 서버 |
| 환경변수/시크릿 | .env 파일 존재 | deny 규칙 + secret-scan 훅 |
| 모노레포 | packages/apps + workspace 설정 | Agent Teams + sparsePaths |
| Docker 사용 | Dockerfile 존재 | container-guard 훅 |
| API 엔드포인트 | 웹 프레임워크 의존성 | API 스펙 도구 + fetch MCP |
| 세션 브릿지 미설정 | SESSION-HANDOFF.md 없음 | 세션 브릿지 설정 |

### Step 4: 평가

스캔 결과 + 패턴 분석 결과를 종합 평가한다.

```bash
EVAL_RESULT=$(sh scout/eval-runner.sh "$PROJECT_DIR" --json)
```

**5축 평가:**
1. **호환성** (25%): 현재 스택과의 통합 용이성
2. **가치** (30%): 생산성/품질 향상 기대값
3. **비용** (15%): 도입/운영 비용 (컨텍스트 오버헤드 포함)
4. **위험** (15%): 부작용/가역성
5. **성숙도** (15%): 안정성/커뮤니티 규모

**권고 등급:**
| 등급 | 점수 | 의미 |
|------|------|------|
| 강력 추천 | 8.0+ | 즉시 도입 권장 |
| 추천 | 6.0~7.9 | 도입 고려 |
| 참고 | 4.0~5.9 | 조건부 도입 |
| 비추천 | <4.0 | 현재 부적합 |

### Step 5: skill-creator 연동 확인

종합 6.0 이상인 도구 중 스킬화 가능한 항목을 표시한다.
사용자가 승인하면 skill-creator의 eval 프레임워크를 통해 스킬 생성을 진행한다.

```
skill-creator 연동 가능 항목:
  - eslint+prettier (7.2점) → 린터/포매터 자동 설정 스킬
  - vitest (7.8점) → 테스트 프레임워크 설정 스킬
```

### Step 6: 보고서 생성

평가 결과를 종합 보고서로 출력한다.

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Scout 보고서
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  프로젝트: /path/to/project
  언어: typescript
  스캔: 5개 소스 / 발견: 8건 / 패턴: 3건
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  강력 추천 (즉시 조치):
  ★★★ [9.2] npm 보안 취약점 2개 (high/critical)
       npm audit fix 또는 수동 업그레이드 필요

  추천 (도입 고려):
  ★★  [7.8] 테스트 미설정: vitest
       빠르고 ESM 네이티브인 테스트 프레임워크
       -> skill-creator 연동 가능
  ★★  [7.2] 린터 미설정: eslint+prettier
       린트+포맷 표준 조합
       -> skill-creator 연동 가능

  참고 (선택적):
  ★   [5.5] /powerup 레슨 추천
       hooks (훅 미설정); agents (에이전트 미설정)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  강력추천: 1 / 추천: 2 / 참고: 1
  skill-creator 연동: 2건
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  다음 단계:
  - 보안 취약점 즉시 해결: npm audit fix
  - 도구 도입 승인 시: skill-creator가 스킬 자동 생성
  - 전체 하네스 재구성: /harness init
```

### Step 7: 이력 기록

스캔/평가 결과를 레지스트리에 기록한다.

```bash
# scout-history/scan-log.jsonl — 스캔 이력
# scout-history/eval-log.jsonl — 평가 이력
```

## 탐색 결과 0건인 경우

"현재 스택에 새 업데이트 없음"을 보고하고 정상 종료한다.
스캔 캐시가 있으면 마지막 스캔 일시를 함께 표시한다.

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Scout 보고서
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  현재 스택에 새 업데이트 없음
  마지막 스캔: 2026-04-03T14:30:00Z (2시간 전)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## 에러 처리

| 상황 | 대응 |
|------|------|
| 레지스트리 없음 | 스캔은 실행하되 이력 기록 생략, "/harness init" 안내 |
| jq 미설치 | 설치 안내 |
| 네트워크 실패 | 해당 소스 스킵 + 경고 |
| 스캔 타임아웃 | 해당 소스 스킵 + 부분 결과 반환 |
| current-stack.json 없음 | 파일 시그니처 기반 언어 감지로 폴백 |

## 연관 커맨드
- `/harness init` — 하네스 초기화 (Scout 추천 사항 반영)
- `/harness audit` — 현재 상태 감사
- `/harness auto-fix` — 자동 수정 가능 항목 적용
- `/harness ci-setup` — CI/CD 파이프라인 설정
