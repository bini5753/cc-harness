---
name: harness-export
description: 하네스 설정을 패키지로 내보냅니다.
disable-model-invocation: true
---

# /harness export

## 트리거 조건

- 사용자가 `/harness export`를 입력할 때
- 사용자가 하네스 설정을 공유하거나 백업하려 할 때 (예: "설정 백업해줘", "다른 프로젝트로 내보내기")

## 실행 흐름

### 1단계: 프로젝트 식별

현재 작업 디렉토리에서 프로젝트 ID를 감지한다.

```
레지스트리 경로: __TRACKED_VAR__/.claude/harness-registry/
프로젝트 디렉토리: <project_dir> (레지스트리 내 현재 프로젝트 폴더)
```

프로젝트 디렉토리가 존재하지 않으면 → **에러: 레지스트리 없음** 처리.

### 2단계: 컴포넌트 목록 조회

내보낼 수 있는 컴포넌트 목록을 레지스트리에서 읽어온다.

```
조회 대상: hooks/, commands/, agents/, profiles/, snapshots/
```

컴포넌트가 하나도 없으면 → **에러: 컴포넌트 없음** 처리.

### 3단계: 필터 적용

`--include` 또는 `--exclude` 옵션이 지정된 경우 컴포넌트 목록을 필터링한다.

- `--include hooks,commands` → hooks와 commands만 포함
- `--exclude snapshots` → snapshots 제외
- 둘 다 없으면 전체 컴포넌트 포함

`--dry-run` 모드인 경우 → 내보낼 컴포넌트 목록만 출력하고 종료.

### 4단계: 내보내기 실행

```bash
sh lifecycle/export.sh <project_dir> --output <path>
```

- `--output`이 지정되지 않은 경우 기본 경로: `./harness-export-<timestamp>.json`
- 디스크 여유 공간 확인 후 실행
- 쓰기 권한 확인 후 실행

### 5단계: 패키지 검증

생성된 파일의 JSON 무결성을 검증한다.

```
검증 항목:
- 유효한 JSON 형식
- 필수 메타데이터 필드 존재 (version, source, exported_at, components)
- 컴포넌트 데이터 완전성
```

### 6단계: 변경 이력 기록

```bash
sh lifecycle/changelog.sh record <dir> export "exported <N> components to <path>"
```

### 7단계: 결과 표시

```
내보내기 완료
  경로: <output_path>
  크기: <file_size>
  포함된 컴포넌트: hooks(<N>), commands(<N>), agents(<N>), profiles(<N>)
  타임스탬프: <exported_at>
```

`--json` 옵션인 경우 JSON 형식으로 출력.

## 옵션

| 옵션 | 기본값 | 설명 |
|------|--------|------|
| `--output <path>` | `./harness-export-<timestamp>.json` | 내보내기 파일 저장 경로 |
| `--include <list>` | (전체) | 포함할 컴포넌트 목록 (쉼표 구분) |
| `--exclude <list>` | (없음) | 제외할 컴포넌트 목록 (쉼표 구분) |
| `--dry-run` | false | 실제 파일 생성 없이 내보낼 목록만 표시 |
| `--json` | false | 결과를 JSON 형식으로 출력 |

## 에러 처리

| 에러 | 원인 | 대응 |
|------|------|------|
| 레지스트리 없음 | 현재 프로젝트에 하네스가 설치되지 않음 | `/harness install` 실행 안내 |
| 컴포넌트 없음 | 필터 적용 후 내보낼 컴포넌트가 없음 | `--include`/`--exclude` 옵션 재확인 안내 |
| 디스크 공간 부족 | 출력 경로의 가용 디스크 공간이 부족 | 다른 경로 지정 또는 공간 확보 안내 |
| 쓰기 권한 없음 | 출력 경로에 쓰기 권한이 없음 | 경로 변경 또는 권한 확인 안내 |

## 연동 커맨드

- `/harness import` — 내보낸 패키지를 다른 프로젝트에 가져올 때
- `/harness rollback` — 이전 상태로 되돌릴 때 (스냅샷 기반)
- `/harness audit` — 현재 하네스 구성을 검사할 때
