---
name: harness-migrate
description: 레지스트리 스키마를 최신 버전으로 마이그레이션합니다.
disable-model-invocation: true
---

# /harness migrate

## 트리거 조건

- 사용자가 `/harness migrate`를 입력할 때
- 스키마 버전 불일치가 감지될 때 (예: `/harness audit`, `/harness import` 실행 중 버전 충돌)
- 사용자가 레지스트리 구조 업그레이드를 요청할 때 (예: "스키마 업그레이드해줘", "마이그레이션 실행")

## 실행 흐름

### 1단계: 현재 스키마 버전 확인

레지스트리의 현재 스키마 버전을 조회한다.

```bash
python3 core/migrate.py check --registry-dir <dir>
```

```
현재 스키마 버전: <current_version>
최신 스키마 버전: <target_version>
레지스트리 경로: <registry_dir>
```

레지스트리가 없으면 → **에러: 레지스트리 없음** 처리.

### 2단계: 마이그레이션 필요 여부 판단

현재 버전과 목표 버전을 비교한다.

```
현재 버전 == 최신 버전 → 에러: 이미 최신 처리
현재 버전 < 최신 버전 → 마이그레이션 필요
```

`--from VERSION`이 지정된 경우 해당 버전을 기준으로 마이그레이션 경로를 계산한다.

`--dry-run` 모드인 경우 → 적용될 마이그레이션 단계 목록만 출력하고 종료.

```
적용 예정 마이그레이션:
  v<N> → v<N+1>: <변경 내용 요약>
  v<N+1> → v<N+2>: <변경 내용 요약>
  ...
```

### 3단계: 백업 스냅샷 생성

마이그레이션 실행 전 현재 레지스트리 상태를 자동으로 스냅샷으로 저장한다.

```bash
sh checker/snapshot.sh <project_dir> --tag snap-pre-migrate-<timestamp>
```

스냅샷 생성 실패 시 → **에러: 백업 실패** 처리.

### 4단계: 마이그레이션 실행

```bash
python3 core/migrate.py run --registry-dir <dir>
```

`--from VERSION`이 지정된 경우:

```bash
python3 core/migrate.py run --registry-dir <dir> --from <VERSION>
```

### 5단계: 검증

마이그레이션 결과를 검증한다.

```
검증 항목:
- schema-version.json이 최신 버전으로 업데이트되었는지 확인
- 디렉토리 구조 무결성 확인
- 필수 레지스트리 파일 존재 여부 확인
```

검증 실패 시 → **에러: 마이그레이션 실패** 처리.  
스냅샷 ID를 이용한 롤백 방법 안내.

### 6단계: 결과 표시 + 변경 이력 기록

```bash
sh lifecycle/changelog.sh record <dir> migrate "migrated schema from v<from> to v<to>"
```

```
마이그레이션 완료
  이전 버전: v<from>
  현재 버전: v<to>
  적용된 단계: <N>개
  소요 시간: <duration>
  스냅샷 ID: <snapshot_id> (롤백 시 사용)
```

`--json` 옵션인 경우 JSON 형식으로 출력.

## 옵션

| 옵션 | 기본값 | 설명 |
|------|--------|------|
| `--dry-run` | false | 실제 변경 없이 적용될 마이그레이션 단계만 표시 |
| `--from VERSION` | (자동 감지) | 마이그레이션 시작 버전을 명시적으로 지정 |
| `--json` | false | 결과를 JSON 형식으로 출력 |

## 에러 처리

| 에러 | 원인 | 대응 |
|------|------|------|
| 레지스트리 없음 | 레지스트리 디렉토리가 존재하지 않음 | `/harness install` 실행 후 재시도 안내 |
| 이미 최신 | 현재 스키마가 이미 최신 버전임 | 별도 조치 불필요 안내 |
| 마이그레이션 실패 | 마이그레이션 실행 중 오류 발생 | 스냅샷 ID로 `/harness rollback` 실행 안내 |
| 백업 실패 | 사전 스냅샷 생성에 실패함 | 디스크 공간 및 권한 확인 후 재시도 안내 |

## 연동 커맨드

- `/harness audit` — 마이그레이션 후 레지스트리 상태를 검사할 때
- `/harness rollback` — 마이그레이션 실패 시 이전 버전으로 되돌릴 때
