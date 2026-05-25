---
name: harness-remote
description: Remote Control 설정을 안내합니다.
disable-model-invocation: true
---

# /harness remote

Remote Control 환경을 설정하고, `$CLAUDE_CODE_REMOTE` 훅을 생성하며, 장시간 세션 최적화 방법을 안내합니다.

## 트리거 조건

다음 중 하나일 때 실행:
- 사용자가 `/harness remote` 입력
- 원격 환경에서 Claude Code를 사용하려 할 때
- `/harness remote --generate-hooks`로 훅 파일 생성 요청
- `/harness remote --json`으로 설정 정보 JSON 출력 요청

## 실행 흐름

### 1단계: 프로젝트 식별

```
현재 디렉토리의 프로젝트 ID와 환경 정보를 결정한다:
1. .claude/harness-project-id 파일이 있으면 그 값을 사용
2. 없으면 디렉토리 이름을 프로젝트 ID로 사용
3. $CLAUDE_CODE_REMOTE 환경 변수 현재 값 확인
4. 기존 Remote Control 관련 훅 파일 목록 확인
```

### 2단계: 플랜 Remote Control 가용성 확인

```bash
python3 automation/plan-capability-checker.py --check remote-control --json
```

- Remote Control이 현재 플랜에서 지원되는지 확인
- 지원 수준(기본/고급) 및 제한 사항 표시

**보안 모델 참고:**
```
Remote Control 보안 특성:
- Auto Mode: 미지원 (원격 세션에서는 수동 승인 필요)
- 세션 타임아웃: 10분 (비활성 시 자동 종료)
- 인증: SSH 키 또는 토큰 기반
- 권한 범위: 로컬 세션과 동일한 파일 시스템 권한
```

### 3단계: Remote Control 설정 가이드 생성

```bash
# remote-advisor 프롬프트에 프로파일 주입
python3 automation/remote-advisor.py \
  --project-id "$PROJECT_ID" \
  --project-type "$TYPE" \
  --inject-profile automation/remote-advisor.md \
  --json
```

- 프로젝트 유형에 맞는 원격 접속 설정 가이드 생성
- SSH 터널링, 포트 포워딩, 인증 방식 안내 포함
- 환경별(서버 / CI / 컨테이너) 설정 차이 표시

**환경별 설정:**
| 환경 | 권장 접속 방식 | 주의 사항 |
|------|--------------|---------|
| 서버 (SSH) | SSH 터널 + tmux | 세션 유지 필수 |
| CI 파이프라인 | 환경 변수 주입 | 시크릿 노출 주의 |
| 컨테이너 | 볼륨 마운트 | 파일 권한 확인 |
| 클라우드 IDE | 내장 터미널 | 타임아웃 설정 확인 |

### 4단계: $CLAUDE_CODE_REMOTE 훅 생성

```bash
# 조건부 훅 생성
python3 automation/remote-hook-generator.py \
  --project-id "$PROJECT_ID" \
  --output .claude/hooks/ \
  --conditional \
  --json
```

- `$CLAUDE_CODE_REMOTE` 값에 따라 조건부로 실행되는 훅 파일 생성
- 원격/로컬 환경별로 다른 동작 분기

**생성되는 훅 예시:**
```bash
# .claude/hooks/remote-session-start.sh
#!/bin/sh
# $CLAUDE_CODE_REMOTE가 설정된 경우에만 실행
if [ -n "$CLAUDE_CODE_REMOTE" ]; then
  echo "원격 세션 시작: $CLAUDE_CODE_REMOTE"
  # 원격 환경 초기화 (로그 디렉토리, 임시 파일 등)
  mkdir -p /tmp/claude-remote-$PROJECT_ID
  export CLAUDE_REMOTE_SESSION_ID="$(date +%s)"
fi
```

```bash
# .claude/hooks/remote-session-stop.sh
#!/bin/sh
if [ -n "$CLAUDE_CODE_REMOTE" ]; then
  # 세션 종료 시 정리
  python3 learner/collect-metrics.sh "$PROJECT_ID" --remote
  rm -rf /tmp/claude-remote-$PROJECT_ID
fi
```

### 5단계: 장시간 세션 최적화 제안

```bash
python3 automation/long-session-optimizer.py \
  --project-id "$PROJECT_ID" \
  --remote \
  --json
```

**최적화 권장 사항:**
| 항목 | 권장 설정 | 이유 |
|------|---------|------|
| 세션 유지 | `tmux` 또는 `screen` 사용 | 10분 타임아웃 방지 |
| 컨텍스트 관리 | 주기적 `/compact` 실행 | 토큰 누적 방지 |
| 자동 저장 | Stop 훅으로 상태 저장 | 세션 단절 대비 |
| 재연결 스크립트 | `.claude/scripts/reconnect.sh` | 빠른 복구 |
| 로그 수집 | 원격 전용 메트릭 경로 | 로컬과 분리 |

### 6단계: 설정 가이드 표시

```
=== Remote Control 설정 가이드: my-project ===

[환경 정보]
  프로젝트 ID:   my-project
  CLAUDE_CODE_REMOTE: (미설정)
  플랜:          Max 20x
  Remote Control: 지원됨

[보안 모델]
  Auto Mode:     미지원 (원격 세션)
  세션 타임아웃: 10분 (비활성 시 자동 종료)
  인증 방식:     SSH 키 기반 권장

[빠른 시작]
  1. SSH 터널 설정:
     ssh -L 8080:localhost:8080 user@remote-host

  2. 환경 변수 설정:
     export CLAUDE_CODE_REMOTE="ssh://user@remote-host"

  3. 세션 유지 (tmux):
     tmux new-session -s claude-remote
     claude  # 세션 내에서 Claude Code 실행

  4. 재연결:
     tmux attach-session -t claude-remote

[생성된 훅]
  .claude/hooks/remote-session-start.sh
  .claude/hooks/remote-session-stop.sh

[장시간 세션 권장]
  - tmux 또는 screen으로 세션 유지
  - 30분마다 /compact 실행 권장
  - Stop 훅으로 자동 메트릭 저장 활성화

훅을 생성하려면: /harness remote --generate-hooks
```

## 옵션

| 플래그 | 설명 |
|--------|------|
| (없음) | Remote Control 설정 가이드 및 현재 상태 표시 |
| `--json` | JSON 형식으로 설정 정보 출력 |
| `--generate-hooks` | `.claude/hooks/`에 원격 전용 훅 파일 생성 |

## 에러 처리

| 상황 | 대응 |
|------|------|
| 플랜 미지원 | "현재 플랜에서 Remote Control을 지원하지 않습니다" 안내 후 종료 |
| `remote-advisor.py` 실패 | 기본 설정 가이드 텍스트 직접 표시, 자동 프로파일 주입 생략 |
| `.claude/hooks/` 쓰기 권한 없음 | 훅 파일 내용을 터미널에 출력 후 수동 저장 안내 |
| `$CLAUDE_CODE_REMOTE` 형식 오류 | 올바른 형식 예시 (`ssh://`, `http://`) 안내 |

## 연동 커맨드

- `/harness auto-mode` — 원격 세션의 Auto Mode 권한 설정 (Auto Mode 미지원 주의)
- `/harness schedule` — 원격 환경에서 실행할 스케줄 작업 설정
- `/harness learn` — 원격 세션 메트릭 수집 및 분석
- `/harness audit` — 원격 환경 설정 감사
