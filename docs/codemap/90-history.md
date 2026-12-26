# 90 · 이력 — 결정 기록과 문서 링크

> last-synced: `0cd9062` (2026-12-26)
> 이 문서는 요약과 링크만 둔다. 결정의 본문은 wiki(ADR · 실험 리포트)와 PR에 있다.

---

## 1. 문서는 어디에 있나

| 종류 | 위치 | 담는 것 |
|---|---|---|
| 왜 · 결정 · 실험 | [wiki](https://github.com/tomass22/Post-web27-BoostAD/wiki) | ADR · PRD · 실험 리포트 · 회고 · 학습 · 팀 프로젝트 아카이브 |
| 실험 묶음 (포트폴리오용) | [wiki 실험 이력 인덱스](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EC%8B%A4%ED%97%98-%EC%9D%B4%EB%A0%A5-%EC%9D%B8%EB%8D%B1%EC%8A%A4) | 실험별 이슈 · PR · wiki 문서, 수치 근거 |
| 지금 구조 | `docs/codemap/` (이 폴더) | 책임 · 흐름 · 불변 조건 · 트랩. 커밋 해시로 코드와 묶임 |
| 작업 단위 | GitHub 이슈 · PR (`tomass22/Post-web27-BoostAD`) | TASK → 하위 이슈(PR 1:1) |

## 2. 시기 구분

| 시기 | 저장소 | 내용 |
|---|---|---|
| 2025.12 – 2026.02 | 팀 저장소 `boostcampwm2025/web27-BoostAD` | 부스트캠프 web27 팀 프로젝트 (팀 PR ~#310) |
| 2026.06 ~ | 이 포크 | 개인 백엔드 실험실 (로드맵 L0 ~ L5). 포크 PR #4 ~ |

팀 시절 문서는 wiki 「📦 팀 프로젝트 아카이브」에 종료 시점 스냅샷으로 있다.

## 3. 주요 결정 요약

### 팀 프로젝트 시기 (wiki 아카이브)

| 결정 | 요지 | 문서 |
|---|---|---|
| 비딩 지출 — 선제적 차감 | 경매 시점에 Redis Lua로 예산을 먼저 잡고, 클릭 확정 · 이탈/만료 환원 | [선제적 차감 결정](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EB%B9%84%EB%94%A9-%EC%A7%80%EC%B6%9C-%ED%9D%90%EB%A6%84-%E2%80%94-%EC%84%A0%EC%A0%9C%EC%A0%81-%EC%B0%A8%EA%B0%90-%EA%B2%B0%EC%A0%95) · [비딩 지출 흐름 최종 아키텍처](https://github.com/tomass22/Post-web27-BoostAD/wiki/RTB-%EB%B9%84%EB%94%A9-%EC%A7%80%EC%B6%9C-%ED%9D%90%EB%A6%84-%EC%B5%9C%EC%A2%85-%EC%95%84%ED%82%A4%ED%85%8D%EC%B2%98) |
| Redis ↔ DB 정합성 | 비딩 경로는 Redis가 진실, DB는 클릭 로그 기준 정산으로 따라옴 | [Redis↔DB 정합성 전략](https://github.com/tomass22/Post-web27-BoostAD/wiki/Redis%E2%86%94DB-%EC%A0%95%ED%95%A9%EC%84%B1-%EC%A0%84%EB%9E%B5) |
| Redis 캐싱 v1 → v4 | 캠페인 본문을 RedisJSON으로, 임베딩은 Worker가 미리 계산 | [Redis 캐싱 아키텍처 진화](https://github.com/tomass22/Post-web27-BoostAD/wiki/Redis-%EC%BA%90%EC%8B%B1-%EC%95%84%ED%82%A4%ED%85%8D%EC%B2%98-%EC%A7%84%ED%99%94-%28v1-%E2%86%92-v4%29) · [Redis 캐싱 전략 최종 아키텍처](https://github.com/tomass22/Post-web27-BoostAD/wiki/Redis-%EC%BA%90%EC%8B%B1-%EC%A0%84%EB%9E%B5-%EC%B5%9C%EC%A2%85-%EC%95%84%ED%82%A4%ED%85%8D%EC%B2%98) |
| 임베딩 큐 | BullMQ `embedding-queue`, 별도 Worker 프로세스 | [BullMQ로 Redis 큐 구현 및 개선](https://github.com/tomass22/Post-web27-BoostAD/wiki/BullMQ%EB%A1%9C-Redis-%ED%81%90-%EA%B5%AC%ED%98%84-%EB%B0%8F-%EA%B0%9C%EC%84%A0) |
| 실시간 통신 | 광고주 대시보드 입찰 로그를 SSE로 | [실시간 통신 기술 비교 및 선택](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EC%8B%A4%EC%8B%9C%EA%B0%84-%ED%86%B5%EC%8B%A0-%EA%B8%B0%EC%88%A0-%EB%B9%84%EA%B5%90-%EB%B0%8F-%EC%84%A0%ED%83%9D) |
| 서킷 브레이커 | 도입 검토(미적용) | [서킷 브레이커 검토](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EC%84%9C%ED%82%B7-%EB%B8%8C%EB%A0%88%EC%9D%B4%EC%BB%A4-%EA%B2%80%ED%86%A0) |

### 실험실 시기

| 단계 | 결정 · 발견 | 이슈 / PR | 문서 |
|---|---|---|---|
| L1 | "Redis 조회 1400배"는 앱 인메모리 캐시 오염이었다. 공정 측정에서 Redis raw 59.1ms > MySQL 15.53ms | #5 / PR #6 | [L1 벤치마크 리포트](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90RTB-%EC%84%B1%EB%8A%A5-%EB%B2%A4%EC%B9%98%EB%A7%88%ED%81%AC-%EB%A6%AC%ED%8F%AC%ED%8A%B8) · [회고](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90RTB-%EC%84%B1%EB%8A%A5-%EA%B3%BC%EC%A0%9C-%ED%9A%8C%EA%B3%A0) · [Cold Start 분석](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90Cold-Start-%EC%8B%AC%EC%B8%B5-%EB%B6%84%EC%84%9D) |
| L1 | spent 차감: Lua와 MySQL 조건부 UPDATE 모두 원자적. 동시 처리량은 Lua가 약 27배 | #5 / PR #6 | [L1 벤치마크 리포트](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90RTB-%EC%84%B1%EB%8A%A5-%EB%B2%A4%EC%B9%98%EB%A7%88%ED%81%AC-%EB%A6%AC%ED%8F%AC%ED%8A%B8) |
| L1 | 조회 경로를 매칭 인덱스(`rtb:match-index`) 1왕복으로 재설계 (56.8 → 6.97ms). RediSearch는 확장 트리거까지 보류 | #8 / PR #9 | [L1 ADR](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90RTB-%EC%BA%90%EC%8B%9C-%EC%A1%B0%ED%9A%8C-%EB%A7%A4%EC%B9%AD-%EC%9D%B8%EB%8D%B1%EC%8A%A4-ADR) · [PRD](https://github.com/tomass22/Post-web27-BoostAD/wiki/L1%E2%80%90RTB-%EC%BA%90%EC%8B%9C-%EC%A1%B0%ED%9A%8C-%EB%A7%A4%EC%B9%AD-%EC%9D%B8%EB%8D%B1%EC%8A%A4-PRD) |
| W | Claude Code 작업 환경: 규칙 주입 훅·커스텀 리뷰 에이전트·변경 로그 훅은 두지 않음, 양식을 정본으로, codemap drift 훅 | TASK #18 / PR #19 · #20 | — |
| L0 | 부하테스트 도구를 k6로 통일 (예정) | #17 | [미니 PC 실험 환경 구성 가이드](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EB%AF%B8%EB%8B%88-PC-%EC%8B%A4%ED%97%98-%ED%99%98%EA%B2%BD-%EA%B5%AC%EC%84%B1-%EA%B0%80%EC%9D%B4%EB%93%9C) |

## 4. 남은 큰 질문 (다음 실험 후보)

- 요청 텍스트 임베딩 추론이 CPU-bound 병목 (RPS 약 110 천장) → 요청 임베딩 캐싱
- 매시 정산이 진행 중인 선차감을 지우는 문제 → [02-flow-ad-serving.md](02-flow-ad-serving.md) §6
- API·Worker를 여러 대로 늘릴 때: cron 중복 실행, TTL 만료 이벤트 중복 환원 → L5
