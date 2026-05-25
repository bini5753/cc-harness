---
name: harness-propagate
description: 승인된 하네스 업데이트를 다른 프로젝트에 전파합니다.
---

# /harness propagate

update-queue에 대기 중인 승인된 업데이트를 선택한 대상 프로젝트에 전파한다.
각 대상에 대해 백업 → 충돌 감지 → 적용 → 검증 순서로 진행한다.

## 사용법
```
/harness propagate [--target <dir>] [--update <id>] [--dry-run] [--verbose] [--json]
```

## 인자
- `--target <dir>`: 특정 프로젝트 디렉토리에만 전파 (미지정 시 업데이트의 targets 사용)
- `--update <id>`: 특정 업데이트만 전파 (미지정 시 전체 대기열)
- `--dry-run`: 실제 변경 없이 전파 계획만 출력
- `--verbose`: 상세 로그 출력
- `--json`: JSON 형식 출력

## 실행 흐름

### Step 1: update-queue 확인

`~/.claude/harness-registry/update-queue/`에서 승인된 업데이트를 수집한다.

```bash
UPDATES=$(ls update-queue/*.json)
```

**0건인 경우:** "update-queue is empty. Nothing to propagate." 출력 후 정상 종료.

### Step 2: 대상 프로젝트 결정

`--target`이 지정되면 해당 디렉토리만 대상으로 한다.
미지정 시 각 업데이트의 `targets` 배열에 나열된 프로젝트를 대상으로 한다.
대상이 없으면 해당 업데이트를 건너뛴다.

### Step 3: 전파 실행 (대상별)

각 대상 프로젝트에 대해 순차 실행:

#### 3-1. 백업

```bash
SNAP_ID=$(sh propagator/backup.sh "$TARGET_DIR" "$UPDATE_ID")
```

대상 프로젝트의 현재 하네스 파일 + 레지스트리 상태를 스냅샷으로 저장한다.
문제 발생 시 `/harness rollback $SNAP_ID`로 복원 가능.

#### 3-2. 충돌 감지

`propagator/conflict-check.md` 프롬프트를 사용하여 업데이트 페이로드와 대상 프로젝트의
기존 설정 사이의 충돌을 감지한다.

**충돌 유형:**
| 유형 | 예시 |
|------|------|
| 파일 충돌 | 같은 설정 파일에 서로 다른 값 |
| 설정 충돌 | allow/deny 규칙 모순 |
| Auto Mode 충돌 | 기존 Auto Mode 규칙과 신규 규칙 불일치 |
| 스케줄 충돌 | 같은 이름의 /loop 프리셋 존재 |

**충돌 발견 시:** 사용자에게 해결 옵션 제시 (deep_merge / overwrite / skip / manual).

#### 3-3. 적용

승인된 페이로드를 대상 프로젝트에 적용:

- **파일 변경**: `payload.files` 맵의 각 파일을 `merge_strategy`에 따라 적용
  - `deep_merge`: 기존 JSON과 깊은 병합 (배열 중복 제거, 딕셔너리 재귀 병합)
  - `overwrite`: 기존 내용 덮어쓰기
  - `append`: 기존 내용 뒤에 추가
- **CLAUDE.md 추가**: `payload.claude_md_append` 내용을 CLAUDE.md 끝에 추가
- **Auto Mode 업데이트** (v5): `payload.auto_mode` 설정을 레지스트리에 저장
- **스케줄 업데이트** (v5): `payload.schedule` 프리셋을 레지스트리에 저장

#### 3-4. 검증

적용 결과를 검증:
- 변경된 파일의 JSON 유효성 검사
- CLAUDE.md 존재 확인
- Auto Mode 규칙의 allow/soft_deny 무모순 확인

### Step 4: 완료 처리

- 적용 완료된 업데이트를 `update-queue/processed/`로 이동
- 전파 이력을 `metrics/propagate-history.jsonl`에 기록
- 보고서 출력

## 출력 형식

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Propagation Report
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Updates: 2
  
  [applied] update-001 → /path/to/project-a
    스냅샷: 20260404-143000-pre-propagate-update-001
    CLAUDE.md updated
    settings.json deep-merged
    
  [applied] update-002 → /path/to/project-a
    스냅샷: 20260404-143001-pre-propagate-update-002
    Auto Mode preset saved
    Schedule preset saved
    
  [skipped] update-001 → /path/to/project-b
    Directory not found
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Applied: 2 / Skipped: 1
  롤백: /harness rollback <snapshot_id>
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

## update-queue 항목 형식

```json
{
  "id": "update-001",
  "type": "tool_suggestion",
  "title": "Add eslint configuration",
  "source": "scout",
  "approved_at": "2026-04-04T10:00:00Z",
  "targets": ["/path/to/project-a", "/path/to/project-b"],
  "payload": {
    "action": "add_config",
    "files": {
      ".claude/settings.json": {
        "merge_strategy": "deep_merge",
        "content": {"permissions": {"allow": ["Read"]}}
      }
    },
    "claude_md_append": "\n## ESLint\n- Run eslint before committing\n",
    "auto_mode": null,
    "schedule": null
  }
}
```

## dry-run 모드

`--dry-run` 지정 시:
- 백업/적용/이동을 수행하지 않음
- 충돌 감지는 정상 실행
- 각 업데이트가 적용될 경우의 변경 사항을 미리 보여줌

## Auto Mode 전파 (v5)

업데이트에 `payload.auto_mode`가 포함된 경우:
- Auto Mode 설정(allow/soft_deny/환경 변수)을 대상 프로젝트에 전파
- `auto-mode/type-presets/`에 프리셋 저장
- 대상 플랜이 Auto Mode를 지원하지 않으면 경고 + `acceptEdits` 폴백 안내

## 스케줄 전파 (v5)

업데이트에 `payload.schedule`이 포함된 경우:
- /loop 프리셋을 `schedules/type-presets/`에 저장
- Desktop Scheduled Tasks 안내 포함
- 기존 같은 이름 프리셋이 있으면 충돌 보고

## 에러 처리

| 상황 | 대응 |
|------|------|
| update-queue 비어 있음 | 정상 종료, "Nothing to propagate" 메시지 |
| 대상 디렉토리 접근 불가 | 해당 프로젝트 스킵 + 경고 로그, 나머지 계속 |
| 백업 실패 | 해당 프로젝트 전파 중단 + 에러 보고 |
| JSON 파싱 실패 | 해당 업데이트 스킵 + 에러 보고 |
| 충돌 감지됨 (자동 해결 불가) | 사용자에게 해결 옵션 제시, 승인 대기 |
| 레지스트리 잠금 실패 | 3회 재시도 후 스킵 + 경고 |

## 롤백

전파 후 문제 발견 시:
```
/harness rollback <snapshot_id>
```
백업 시 생성된 스냅샷으로 대상 프로젝트를 전파 이전 상태로 복원.

## 연관 커맨드
- `/harness scout` — 업데이트 탐색 (update-queue에 항목 추가)
- `/harness rollback` — 전파 이전 상태로 복원
- `/harness audit` — 현재 하네스 상태 감사
- `/harness auto-mode` — Auto Mode 설정 관리
- `/harness schedule` — 스케줄 프리셋 관리
