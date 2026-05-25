---
name: harness-import
description: 하네스 설정 패키지를 가져옵니다.
disable-model-invocation: true
---

# /harness import

## 트리거 조건

- 사용자가 `/harness import`를 입력할 때
- 사용자가 다른 프로젝트의 설정을 현재 프로젝트에 적용하려 할 때 (예: "설정 가져오기", "다른 프로젝트 설정 적용해줘")

## 실행 흐름

### 1단계: 패키지 파일 확인

지정된 패키지 파일이 존재하고 유효한 JSON인지 확인한다.

```
확인 항목:
- 파일 존재 여부
- 유효한 JSON 형식 여부
- 필수 최상위 필드 존재 여부 (version, source, components)
```

파일이 없으면 → **에러: 파일 없음** 처리.  
JSON 파싱 실패 시 → **에러: 잘못된 JSON** 처리.

### 2단계: 패키지 메타데이터 표시

패키지의 기본 정보를 사용자에게 표시한다.

```
패키지 정보
  버전: <schema_version>
  출처: <source_project>
  내보낸 날짜: <exported_at>
  포함된 컴포넌트: hooks(<N>), commands(<N>), agents(<N>), profiles(<N>)
```

### 3단계: 스키마 호환성 검사

패키지의 스키마 버전과 현재 설치된 하네스의 스키마 버전을 비교한다.

```
현재 스키마 버전: <current_version>
패키지 스키마 버전: <package_version>
```

버전이 호환되지 않으면 → **에러: 호환 불가 스키마** 처리.  
마이그레이션이 필요한 경우 `/harness migrate` 실행 안내.

### 4단계: 충돌 감지

패키지의 컴포넌트와 현재 프로젝트의 기존 설정 간 충돌을 감지한다.

```
충돌 유형:
- 동일한 이름의 훅/커맨드/에이전트 존재
- 설정 키 충돌
```

충돌이 있고 `--mode`가 지정되지 않은 경우 → 충돌 목록 표시 후 **에러: 충돌 감지** 처리.  
`--mode merge` → 기존 설정 유지하고 새 항목만 추가.  
`--mode overwrite` → 충돌 시 패키지 내용으로 덮어쓰기.

`--dry-run` 모드인 경우 → 충돌 목록 및 적용 예정 변경사항만 출력하고 종료.

### 5단계: 안전 스냅샷 생성

가져오기 실행 전 현재 상태를 스냅샷으로 저장한다.

```bash
sh checker/snapshot.sh <project_dir> --tag pre-import
```

스냅샷 생성 실패 시에도 사용자 확인 후 계속 진행 가능.

### 6단계: 가져오기 실행

```bash
sh lifecycle/import.sh <package> <project_dir> --mode <merge|overwrite>
```

- `--include`가 지정된 경우 해당 컴포넌트만 가져옴
- `--exclude`가 지정된 경우 해당 컴포넌트 제외

### 7단계: 결과 표시 + 변경 이력 기록

```bash
sh lifecycle/changelog.sh record <dir> import "imported <N> components from <source> (mode: <mode>)"
```

```
가져오기 완료
  적용된 컴포넌트: hooks(<N>), commands(<N>), agents(<N>), profiles(<N>)
  모드: <merge|overwrite>
  충돌 처리: <N>건
  스냅샷 ID: <snapshot_id> (롤백 시 사용)
```

`--json` 옵션인 경우 JSON 형식으로 출력.

## 옵션

| 옵션 | 기본값 | 설명 |
|------|--------|------|
| `--mode <merge\|overwrite>` | (필수, 충돌 시) | 충돌 처리 방식: merge는 기존 유지, overwrite는 패키지 우선 |
| `--include <list>` | (전체) | 가져올 컴포넌트 목록 (쉼표 구분) |
| `--exclude <list>` | (없음) | 제외할 컴포넌트 목록 (쉼표 구분) |
| `--dry-run` | false | 실제 변경 없이 적용 예정 내용만 표시 |
| `--json` | false | 결과를 JSON 형식으로 출력 |

## 에러 처리

| 에러 | 원인 | 대응 |
|------|------|------|
| 파일 없음 | 지정한 패키지 파일이 존재하지 않음 | 파일 경로 재확인 안내 |
| 잘못된 JSON | 패키지 파일이 유효하지 않은 JSON 형식 | 파일 손상 여부 확인, 재내보내기 안내 |
| 호환 불가 스키마 | 패키지 스키마 버전이 현재 하네스와 맞지 않음 | `/harness migrate` 실행 후 재시도 안내 |
| 충돌 감지 | 기존 설정과 충돌하는 항목 존재 | `--mode merge` 또는 `--mode overwrite` 지정 안내 |

## 연동 커맨드

- `/harness export` — 현재 프로젝트 설정을 패키지로 내보낼 때
- `/harness rollback` — 가져오기 전 상태로 되돌릴 때 (스냅샷 ID 사용)
- `/harness audit` — 가져오기 후 현재 구성을 검사할 때
