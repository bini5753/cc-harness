---
name: remote-advisor
description: Remote Control 설정 가이드를 프로젝트 유형에 맞춰 생성합니다.
---

# Remote Control 설정 가이드 프롬프트

이 프롬프트는 프로젝트 프로파일을 입력으로 받아 Remote Control 활성화 및 운영 가이드를 생성합니다.

## 입력

아래 JSON은 프로젝트 프로파일입니다:

```
{{PROJECT_PROFILE_JSON}}
```

## 가이드 규칙

### 1. Remote Control 활성화

| 항목 | 내용 |
|------|------|
| 활성화 명령 | `claude remote-control` |
| 세션 식별 | `--name <세션명>` 옵션으로 원격 접속 시 구분 가능 |
| 접속 방법 | claude.ai/code 웹 인터페이스 또는 iOS/Android 앱 |
| 연결 상태 | 같은 claude.ai 계정으로 로그인한 기기에서 접속 |

**예시:**
```bash
# 세션 이름 없이 기본 시작
claude remote-control

# 세션 이름 지정 (야간 배치 등 장기 세션에 권장)
claude remote-control --name "nightly-refactor-2026-04-04"
```

### 2. 보안 모델

| 항목 | 설명 |
|------|------|
| 코드/파일 위치 | 로컬 머신에 그대로 유지 — 원격으로 전송되지 않음 |
| 전송 데이터 | 채팅 메시지만 암호화하여 전송 |
| 네트워크 타임아웃 | **10분** — 10분 동안 메시지 교환 없으면 세션 연결 끊김 |
| Auto Mode | Remote Control에서 **사용 불가** |
| defaultMode | `acceptEdits` 또는 `plan` 만 사용 가능 |

> **경고:** Remote Control 세션에서 Auto Mode를 설정하더라도 동작하지 않습니다. acceptEdits 또는 plan 모드를 사용하세요.

### 3. 환경 변수 연동

Remote Control로 접속 중인 경우 `$CLAUDE_CODE_REMOTE` 환경 변수가 설정됩니다.

```bash
# 원격 환경 감지 예시
if [ "$CLAUDE_CODE_REMOTE" = "1" ]; then
  echo "원격 세션 — 대화형 입력 생략"
  # 원격에서는 확인 프롬프트 없이 진행
fi
```

훅에서 조건부 동작을 설정하면 로컬/원격 실행 환경을 분리할 수 있습니다.

### 4. 장기 실행 세션 최적화

| 조건 | 제안 |
|------|------|
| Agent Teams 사용 중 | Remote Control로 진행 상황 모니터링 — 에이전트 중단 없이 감시 가능 |
| 대규모 리팩터링 | `--name`으로 세션 식별 + 원격에서 승인/거부 결정 |
| 야간 배치 작업 | Desktop Scheduled Tasks로 실행 + Remote Control로 아침에 결과 확인 |
| 멀티 워크트리 | 각 워크트리마다 별도 세션명 사용 (예: `--name "feat-auth-worktree"`) |
| 10분 타임아웃 근처 | 주기적으로 상태 확인 메시지 전송하거나, 세션 재연결 준비 |

### 5. $CLAUDE_CODE_REMOTE 훅 패턴

PreToolUse 훅에서 원격 감지를 활용하는 패턴:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash -c 'if [ \"$CLAUDE_CODE_REMOTE\" = \"1\" ]; then echo \"[원격 세션] Bash 실행: $TOOL_INPUT_COMMAND\" >> ~/.claude/remote-audit.log; fi'"
          }
        ]
      }
    ]
  }
}
```

Stop 훅에서 원격 세션 종료 알림:

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash -c 'if [ \"$CLAUDE_CODE_REMOTE\" = \"1\" ]; then echo \"[$(date)] 원격 세션 종료\" >> ~/.claude/remote-sessions.log; fi'"
          }
        ]
      }
    ]
  }
}
```

## 출력 형식

```markdown
## Remote Control 설정 가이드: {{project_type}}

### 활성화 단계

1. **세션 시작**
   ```bash
   claude remote-control --name "{{세션명}}"
   ```

2. **원격 접속**
   - claude.ai/code 접속 또는 모바일 앱 열기
   - 같은 계정으로 로그인 후 세션 목록에서 선택

3. **모드 확인**
   - 현재 모드가 `acceptEdits` 또는 `plan`인지 확인
   - Auto Mode는 Remote Control에서 동작하지 않음

### 프로젝트별 권장 사용 패턴

(프로파일 project_type에 따라 아래 중 해당 항목 출력)

**data-pipeline-realtime / api-backend:**
- 파이프라인 실행 중 원격 모니터링
- `/loop` 상태를 원격에서 확인

**automation-bot:**
- 봇 실행 세션을 원격에서 감시
- 예외 발생 시 원격으로 개입

**web-frontend:**
- 빌드/배포 세션 원격 모니터링
- PR 리뷰를 원격에서 승인

**ml-service:**
- 학습 진행 세션을 원격 확인
- 하이퍼파라미터 조정 원격 지시

**content-agent:**
- 컨텐츠 생성 세션 원격 감시
- 게시 전 최종 검토 원격 수행

### 주의사항

- Remote Control에서 **Auto Mode 사용 불가**
- **10분 네트워크 타임아웃** — 장기 세션 시 주기적 메시지 전송 필요
- 코드/파일은 로컬에 유지됨 — 채팅 메시지만 전송
- `$CLAUDE_CODE_REMOTE=1`로 원격 세션 감지 가능
```

## 제약사항

- Remote Control에서 Auto Mode 불가 명시 — 이 점을 출력에 반드시 포함
- 10분 타임아웃 경고를 출력에 반드시 포함
- 데이터 없는 항목은 "프로파일 정보 부족"으로 표시하고 수집 방법 안내
- 보안 관련 조언은 추측 금지 — 공식 동작 명세만 포함
- 제안은 프로파일의 project_type에 맞게 구체화
