# Conflict Check — 전파 충돌 감지

승인된 업데이트를 대상 프로젝트에 적용하기 전에, 기존 설정과의 충돌 여부를 분석한다.
이 프롬프트는 propagate.sh에서 Claude에게 호출될 때 사용된다.

## 입력

다음 데이터가 컨텍스트로 제공된다:

1. **업데이트 페이로드** — `update-queue/*.json`의 payload 객체
2. **대상 프로젝트 현재 상태**:
   - `CLAUDE.md` 내용
   - `.claude/settings.json` (존재 시)
   - `.claude/hooks/` 목록 (존재 시)
   - `.claude/commands/` 목록 (존재 시)
   - `.claude/agents/` 목록 (존재 시)
   - `.claude/rules/` 목록 (존재 시)

## 충돌 유형

### 1. 파일 충돌
- 업데이트가 수정하려는 파일이 이미 사용자 커스텀 설정을 포함
- 같은 파일에 대해 여러 업데이트가 동시에 대기 중
- 파일 인코딩/형식 불일치

**감지 방법:**
- 페이로드의 `files` 키와 대상 프로젝트의 기존 파일 비교
- `merge_strategy`가 `overwrite`인데 대상 파일에 사용자 커스텀 내용 존재 → 충돌

### 2. 설정 충돌
- `permissions.deny`에 이미 등록된 패턴과 업데이트의 `permissions.allow`가 모순
- 훅 이벤트 중복 (같은 이벤트에 여러 훅 등록)
- 가드레일 규칙 충돌 (새 규칙이 기존 규칙과 모순)

**감지 방법:**
- `settings.json`의 `permissions.deny` ↔ 업데이트 `permissions.allow` 교차 검사
- 훅 `event` 필드 중복 확인
- 가드레일 `condition` 겹침 확인

### 3. Auto Mode 충돌 (v5)
- 대상 프로젝트가 이미 Auto Mode 설정을 보유하고 업데이트가 다른 규칙을 제안
- `allow` 목록과 `soft_deny` 목록 사이의 모순
- 대상 프로젝트의 플랜(Free/Pro/Team)이 Auto Mode를 지원하지 않음

**감지 방법:**
- 기존 Auto Mode 프리셋과 업데이트 Auto Mode 설정 비교
- `plan-capabilities/capability-map.json`에서 Auto Mode 가용성 확인
- `allow` ∩ `soft_deny` 교집합 확인 → 비어 있어야 정상

### 4. 스케줄 충돌 (v5)
- 같은 이름의 /loop 프리셋이 이미 존재하고 내용이 다름
- 스케줄 간격이 비용 상한을 초과
- Desktop Scheduled Tasks와 /loop 프리셋의 중복

**감지 방법:**
- `schedules/type-presets/` 내 같은 이름 파일 존재 여부
- 기존 스케줄 + 신규 스케줄의 총 예상 비용 계산

### 5. 의존성 충돌
- 업데이트가 요구하는 도구/MCP 서버가 대상 프로젝트에 설치되지 않음
- 버전 호환성 문제

**감지 방법:**
- 페이로드의 `dependencies` 필드와 대상 프로젝트 `package.json`/`requirements.txt` 비교

## 해결 전략

각 충돌에 대해 다음 옵션을 제시:

| 전략 | 설명 | 적용 조건 |
|------|------|----------|
| **deep_merge** | 기존 설정과 신규 설정을 깊은 병합 | 설정 파일 (JSON) |
| **append** | 기존 내용 뒤에 추가 | CLAUDE.md, 규칙 파일 |
| **overwrite** | 기존 내용을 신규로 대체 (스냅샷 필수) | 명시적 사용자 승인 시 |
| **skip** | 해당 항목 적용 생략 | 충돌 해소 불가 시 |
| **manual** | 사용자에게 수동 병합 요청 | 복잡한 충돌 시 |

## 출력 형식

```json
{
  "update_id": "update-001",
  "target_project": "/path/to/project",
  "conflicts": [
    {
      "type": "settings_conflict",
      "severity": "warning",
      "description": "permissions.allow에 'Bash(npm test*)'가 있으나 deny에 'Bash(npm*)'가 존재",
      "file": ".claude/settings.json",
      "resolution": "deep_merge",
      "resolution_detail": "deny 규칙이 더 구체적인 allow보다 우선하므로 사용자 확인 필요"
    }
  ],
  "conflict_count": 1,
  "can_auto_resolve": false,
  "recommendation": "사용자에게 deny 규칙 검토 요청"
}
```

## 충돌 없음 시

```json
{
  "update_id": "update-001",
  "target_project": "/path/to/project",
  "conflicts": [],
  "conflict_count": 0,
  "can_auto_resolve": true,
  "recommendation": "충돌 없음 — 즉시 적용 가능"
}
```

## 주의사항

- 충돌 감지는 **보수적**으로 수행: 의심스러우면 충돌로 보고
- 사용자 커스텀 설정(`custom-rules/`, 수동 편집된 CLAUDE.md 섹션)은 절대 자동 덮어쓰지 않음
- 스냅샷이 이미 생성되었으므로 롤백 가능함을 결과에 명시
- Auto Mode 충돌은 `acceptEdits` 폴백을 항상 제시
- 스케줄 충돌은 기존 스케줄 유지를 기본으로 제시
