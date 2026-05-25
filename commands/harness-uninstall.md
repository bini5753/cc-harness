---
name: harness-uninstall
description: 프로젝트에서 cc-harness를 완전히 제거합니다.
disable-model-invocation: true
---

# /harness uninstall

> ⚠️ 이 작업은 되돌릴 수 있습니다. 스냅샷 ID를 기록해 두세요.

## 트리거 조건

- 사용자가 `/harness uninstall`을 입력할 때
- 사용자가 현재 프로젝트에서 cc-harness를 완전히 제거하려 할 때 (예: "하네스 제거해줘", "cc-harness 삭제")

## 실행 흐름

### 1단계: 자동 스냅샷 생성

제거 전 현재 상태를 자동으로 스냅샷으로 저장한다.

```bash
sh checker/snapshot.sh <project_dir> --tag snap-pre-uninstall-<timestamp>
```

스냅샷 ID를 기록해 두어 제거 후 복구 시 사용한다.  
스냅샷 생성 실패 시 → **에러: 스냅샷 실패** 처리 (계속 진행하려면 `--force` 사용).

### 2단계: 제거 대상 목록 표시

제거될 항목 전체를 사용자에게 표시한다.

```
제거 대상 목록
  훅(hooks):
    - <hook_name> (<hook_file_path>)
    ...
  커맨드(commands):
    - <command_name> (<command_file_path>)
    ...
  에이전트(agents):
    - <agent_name> (<agent_file_path>)
    ...
  CLAUDE.md 섹션:
    - cc-harness 관련 섹션 (<N>개)
  레지스트리 항목:
    - __TRACKED_VAR__/.claude/harness-registry/<project_id>/
```

### 3단계: 수동 수정 파일 diff 표시 + 확인 요청

하네스 설치 이후 사용자가 직접 수정한 파일이 있으면 diff를 표시한다.

```
수동 수정이 감지된 파일:
  - <file_path> (마지막 수정: <timestamp>)
    <diff 내용>

이 파일들은 제거 시 함께 삭제됩니다. 계속하시겠습니까?
```

`--force` 옵션인 경우 → 이 단계 건너뜀.

### 4단계: 사용자 승인

사용자에게 최종 확인을 요청한다.

```
위 항목들을 모두 제거하시겠습니까? (yes/no)
```

`--dry-run` 모드인 경우 → 제거될 항목 목록만 출력하고 종료.  
`--force` 옵션인 경우 → 승인 요청 건너뜀.  
사용자가 거부하면 → 작업 취소.

### 5단계: 제거 실행

```bash
sh lifecycle/uninstall.sh <project_dir>
```

레지스트리 접근 불가 시 → **에러: 레지스트리 접근 불가** 처리.

### 6단계: 완료 메시지 + 스냅샷 ID 표시

```
cc-harness 제거 완료
  제거된 항목: hooks(<N>), commands(<N>), agents(<N>)
  CLAUDE.md 복원: 완료
  레지스트리 항목 삭제: 완료

복구 방법:
  스냅샷 ID: <snapshot_id>
  명령어: /harness rollback --snapshot <snapshot_id>
```

`--json` 옵션인 경우 JSON 형식으로 출력.

## 옵션

| 옵션 | 기본값 | 설명 |
|------|--------|------|
| `--dry-run` | false | 실제 제거 없이 제거될 항목 목록만 표시 |
| `--force` | false | 수동 수정 파일 확인 및 사용자 승인 단계 건너뜀 |
| `--json` | false | 결과를 JSON 형식으로 출력 |

## 에러 처리

| 에러 | 원인 | 대응 |
|------|------|------|
| 하네스 미설치 | 현재 프로젝트에 cc-harness가 설치되어 있지 않음 | `/harness install` 실행 안내 |
| 스냅샷 실패 | 제거 전 스냅샷 생성에 실패함 | `--force` 옵션으로 스냅샷 없이 진행하거나 원인 해결 안내 |
| 레지스트리 접근 불가 | 레지스트리 디렉토리에 접근할 수 없음 | 권한 확인 및 경로 유효성 점검 안내 |

## 연동 커맨드

- `/harness rollback` — 제거 후 스냅샷을 이용해 복구할 때
- `/harness export` — 제거 전 설정을 패키지로 백업할 때
