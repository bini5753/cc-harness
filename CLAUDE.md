# cc-harness 개발 프로젝트

이 프로젝트는 cc-harness(자동 진화형 하네스 관리 시스템)를 개발한다.
전체 설계 문서는 docs/ 디렉토리에 3개 파일로 분할되어 있다.

## 현재 상태
- **현재 Phase: 12 (미래)**
- 완료된 Phase: 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 10.5, 11
- 상세 진행 상태: PROGRESS.md 참조

## 작업 프로토콜
1. Phase 시작 시 → docs/PART3-implementation.md의 해당 Phase 체크리스트를 읽어라
2. 아키텍처 참조 필요 시 → docs/PART1-architecture.md를 읽어라
3. 컴포넌트 상세 필요 시 → docs/PART2-components.md를 읽어라
4. 항상 계획서 → 승인 → 개발 → 스모크 테스트 순서를 지켜라
5. 스모크 테스트 통과 없이 다음 Phase로 넘어가지 마라

## 문서 읽기 가이드
| Phase | 반드시 읽을 파일 | 참고할 파일 |
|-------|----------------|------------|
| 1 | PART3 (Phase 1 + 스킬 구조 + 지시사항) | PART1 (아키텍처 개요) |
| 2 | PART3 (Phase 2) + PART2 (프로파일러) | PART1 (컨텍스트 전략) |
| 3 | PART3 (Phase 3) + PART2 (환경 생성기, 컴포넌트 A~N) | PART1 (전략 섹션들) |
| 4 | PART3 (Phase 4) + PART2 (프리플라이트) | — |
| 5~9 | PART3 (해당 Phase) + PART2 (해당 레이어) | PART1 (필요 시) |
| 10~11 | PART3 (해당 Phase) + PART2 (해당 레이어) | PART1 (Auto Mode/Cloud) |

## Max 20x 플랜 특성
- Auto Mode: 사용 불가 → acceptEdits 기본, 코드에는 플랜 분기 로직 구현
- Code Review: 사용 불가 → 커스텀 code-reviewer 에이전트로 대체
- Cloud Tasks: 사용 가능
- Agent Teams: 사용 가능 (Opus 4.6)
- 컨텍스트: 1M 토큰
