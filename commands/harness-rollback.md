---
name: harness-rollback
description: 스냅샷을 기반으로 하네스를 이전 상태로 복원합니다. 레지스트리 + 프로젝트 하네스 파일을 함께 복원합니다.
---

# /harness rollback

스냅샷 기반으로 하네스 설정을 이전 상태로 되돌린다. 레지스트리와 프로젝트 파일(.claude/, CLAUDE.md)을 모두 복원한다.

## 사용법
```
/harness rollback                     # 스냅샷 목록 표시 후 선택
/harness rollback <snapshot-id>       # 특정 스냅샷으로 복원
/harness rollback <snapshot-id> --dry-run  # 복원 미리보기
/harness rollback --latest            # 가장 최근 스냅샷으로 복원
```

## 인자
- `snapshot-id`: 복원할 스냅샷 ID (예: `20260403-143000-preflight`)
- `--dry-run`: 복원 대상 파일만 나열, 실제 변경 없음
- `--latest`: 가장 최근 스냅샷 자동 선택

## 실행 흐름

### Step 1: 스냅샷 목록 조회

```bash
sh checker/snapshot.sh list
```

스냅샷 ID가 지정되지 않으면 목록을 출력하고 사용자에게 선택을 요청한다.

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  사용 가능한 스냅샷
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  1. 20260403-143000-preflight   [preflight]  2026-04-03T14:30:00Z
  2. 20260403-120000-manual      [manual]     2026-04-03T12:00:00Z
  3. 20260402-180000-preflight   [preflight]  2026-04-02T18:00:00Z
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  복원할 스냅샷 ID를 입력하세요.
```

### Step 2: 스냅샷 검증

선택된 스냅샷이 유효한지 확인한다:

1. 스냅샷 디렉토리 존재 확인
2. metadata.json 존재 + 파싱 가능
3. 스냅샷 harness_version과 현재 버전 비교
4. 스냅샷 내용 요약 출력

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  스냅샷 정보
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  ID:      20260403-143000-preflight
  라벨:    preflight
  생성일:  2026-04-03T14:30:00Z
  버전:    0.1.0
  프로젝트: /Users/dev/trading-bot
  
  포함 항목:
    Registry:  schema-version.json, guardrails/, profiles/
    Project:   CLAUDE.md, .claude/settings.json, .claude/hooks/
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### Step 3: --dry-run 분기

`--dry-run`이면 복원 대상 파일 목록만 출력하고 종료한다.

```bash
sh checker/snapshot.sh restore "$SNAPSHOT_ID" "$PROJECT_DIR" --dry-run
```

### Step 4: 안전 스냅샷 생성

복원 전에 현재 상태를 자동 백업한다.

```bash
SAFETY_SNAP=$(sh checker/snapshot.sh create "$PROJECT_DIR" "pre-restore")
```

이 안전 스냅샷이 있으므로 복원 후에도 원래 상태로 되돌릴 수 있다.

### Step 5: 사용자 승인

복원 대상을 보여주고 승인을 요청한다.

```
다음 파일이 복원됩니다:
  - CLAUDE.md (현재 52줄 → 스냅샷 45줄)
  - .claude/settings.json
  - .claude/hooks/ (3개 파일)
  - Registry: guardrails/, profiles/

⚠️ 현재 상태는 안전 스냅샷에 저장됨: pre-restore-20260403-150000
   복원을 진행할까요?
```

### Step 6: 복원 실행

```bash
sh checker/snapshot.sh restore "$SNAPSHOT_ID" "$PROJECT_DIR"
```

**복원 순서:**
1. 레지스트리 파일 복원 (guardrails, profiles, security 등)
2. 프로젝트 파일 복원 (CLAUDE.md, .claude/)
3. 스냅샷 디렉토리는 보존 (삭제하지 않음)

### Step 7: 복원 후 검증

복원 완료 후 프리플라이트를 재실행하여 상태를 확인한다.

```bash
sh checker/preflight.sh "$PROJECT_DIR" --no-snapshot
```

**출력 형식:**
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  복원 완료
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  소스:    20260403-143000-preflight
  안전본:  20260403-150000-pre-restore
  상태:    프리플라이트 20/20 통과
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## 에러 처리

| 상황 | 대응 |
|------|------|
| 스냅샷 없음 | "스냅샷이 없습니다. /harness init을 실행하면 프리플라이트 시 자동 생성됩니다." |
| 스냅샷 ID 불일치 | "스냅샷을 찾을 수 없습니다: {id}. 'sh checker/snapshot.sh list'로 확인하세요." |
| 버전 불일치 | "스냅샷 버전({snap_ver})과 현재 버전({cur_ver})이 다릅니다. 호환성 문제가 있을 수 있습니다. 계속할까요?" |
| 안전 스냅샷 생성 실패 | "안전 스냅샷 생성에 실패했습니다. 복원을 중단합니다." + 원인 표시 |
| 복원 중 오류 | 안전 스냅샷으로 자동 롤백 시도 |
| 레지스트리 없음 | "레지스트리가 없습니다. /harness init을 먼저 실행하세요." |

## 연관 커맨드
- `/harness init` — 프리플라이트 통과 시 자동 스냅샷 생성
- `/harness audit` — 현재 상태 감사
- `/harness export` — 전체 설정 내보내기 (스냅샷보다 포괄적)
