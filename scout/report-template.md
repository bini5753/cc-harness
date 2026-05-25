---
name: scout-report
description: 스카우트 평가 보고서 템플릿. 사용자에게 탐색/평가 결과를 보여준다.
---

# Scout 탐색 보고서

## 개요

| 항목 | 값 |
|------|---|
| 프로젝트 | $PROJECT_DIR |
| 언어 | $LANGUAGE |
| 스캔 소스 | $SOURCES_SCANNED개 |
| 발견 항목 | $FINDING_COUNT건 |
| 패턴 감지 | $PATTERN_COUNT건 |
| 평가 완료 | $EVAL_COUNT건 |
| 스캔 일시 | $TIMESTAMP |

## 결과 요약

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Scout 보고서
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

### 강력 추천 (즉시 조치)

$STRONGLY_RECOMMENDED_ITEMS

> 보안 취약점이나 핵심 도구 누락 등, 즉시 조치가 필요한 항목

### 추천 (도입 고려)

$RECOMMENDED_ITEMS

> 생산성/품질 향상에 기여할 수 있는 항목

### 참고 (선택적)

$NOTABLE_ITEMS

> 프로젝트 특성에 따라 도입을 고려할 수 있는 항목

## 다음 단계

발견된 항목에 대한 조치:

1. **보안 취약점**: `npm audit fix` / `pip-audit` 등으로 즉시 해결
2. **도구 추천**: 해당 도구 설치 + 프로젝트 설정에 통합
3. **MCP 서버**: `settings.json`의 `mcpServers`에 추가
4. **워크플로우**: `/harness init`으로 권장 설정 적용
5. **skill-creator 연동**: 종합 6.0+ 도구에 대해 스킬 자동 생성 검토

### 자동 적용 가능 항목

다음 커맨드로 일부 추천 사항을 자동 적용할 수 있습니다:

```
/harness init          — 전체 하네스 재구성 (추천 사항 반영)
/harness auto-fix      — 자동 수정 가능 항목 적용
/harness ci-setup      — CI/CD 파이프라인 설정
```

## 이력

이 보고서는 레지스트리의 `scout-history/` 디렉토리에 기록됩니다.
이전 스캔 결과와 비교하여 개선 추이를 추적할 수 있습니다.
