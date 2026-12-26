# BoostAD codemap — INDEX

> last-synced: `0cd9062` (2026-12-26)
> 이 해시 이후 커밋이 있으면 세션 시작 훅(`.claude/hooks/session-start.sh`)이 몇 커밋 뒤처졌고 어느 영역이 바뀌었는지 알려 준다.

**지금 코드의 구조 · 흐름 · 설계 계약 · 함정**을 적은 지도다. 왜 그렇게 정했는지(ADR) · 실험 결과는 [wiki](https://github.com/tomass22/Post-web27-BoostAD/wiki)에, 작업 단위는 GitHub 이슈 · PR에 있다.

---

## 1. 30초 요약

- 개발 블로그에 SDK를 심으면, 글이 열릴 때 **RTB 경매**로 광고를 하나 고른다. 매칭은 태그 **임베딩 유사도**(Xenova MiniLM)다.
- 예산은 경매 시점에 **Redis Lua로 선차감** → 클릭이면 확정, 이탈 · 15분 무응답이면 환원. MySQL은 **클릭 로그 기준 cron 정산**으로 따라온다.
- 후보 조회는 **매칭 인덱스 `rtb:match-index`(Hash) 1왕복** → 생존자만 본문 조회.
- 프로세스는 **API**(HTTP · cron · 요청 임베딩)와 **Worker**(태그 임베딩 Job · TTL 만료 환원) 둘.

```mermaid
flowchart LR
  Reader(("독자")) --> SDK["sdk.js<br/>(블로그)"]
  SDK -->|"decision · view · click · dismiss"| NGX[nginx]
  FE["frontend<br/>(광고주 · 퍼블리셔)"] -->|"/api/*"| NGX
  NGX --> API["API<br/>NestJS"]
  API <--> R[("Redis + RedisJSON<br/>캠페인 캐시 · 매칭 인덱스 · spent · 멱등 · 환원")]
  API <--> DB[("MySQL<br/>원장 · 로그")]
  API -->|"embedding-queue"| R
  W["Worker"] <--> R
  R -. "rollback 만료 이벤트" .-> W
  API -->|SSE| FE
  P["Prometheus · Grafana"] -->|"/api/metrics"| NGX
```

## 2. 문서 목록

| # | 문서 | 언제 읽나 |
|---|---|---|
| 01 | [개요](01-overview.md) | 처음. 저장소 구조 · 전역 설정 · 모듈 지도 |
| 02 | [광고 서빙과 예산 생명주기](02-flow-ad-serving.md) | 경매 · 노출 · 클릭 · 정산을 건드릴 때. **가장 중요한 흐름** |
| 10 | [BE · RTB 입찰 엔진](10-be-rtb.md) | 매칭 · 점수 · 선정 · 매칭 인덱스 |
| 11 | [BE · 캠페인](11-be-campaign.md) | 캠페인 CRUD · 크레딧 · 정산 cron |
| 12 | [BE · Redis · 캐시 · 큐 · Worker](12-be-cache-redis-queue-worker.md) | 캐시 키 · Lua · BullMQ · TTL 환원 |
| 13 | [BE · 인증 · 사용자 · 광고주 · 퍼블리셔](13-be-auth-user-advertiser-publisher.md) | 로그인 · 잔액 · 대시보드 통계 |
| 14 | [BE · 로그 · 입찰 로그 · 메트릭 · 벤치마크](14-be-log-bidlog-metrics.md) | 로그 테이블 · SSE · Prometheus · 측정 엔드포인트 |
| 15 | [BE · 블로그 · 결제 · 이미지 · 태그 · 공통](15-be-etc.md) | blogKey 가드 · Toss · 업로드 · 태그 상수 |
| 19 | [데이터 모델](19-data-model.md) | 테이블 · ERD · Redis 키 전체 목록 |
| 20 | [Frontend](20-frontend.md) | 백엔드 계약(응답 형식 · 쿠키 · SSE)이 바뀔 때 |
| 30 | [SDK](30-sdk.md) | 서버로 오는 요청의 출처 · 페이로드 |
| 40 | [인프라](40-infra.md) | 로컬 실행 · compose · nginx · 모니터링 · CI/CD |
| 90 | [이력](90-history.md) | 결정 요약 · wiki · 이슈 · PR 링크 |

## 3. 소스 경로 → 문서 매핑

구조를 바꾼 작업이 끝나면 이 표대로 해당 문서를 고치고 그 문서와 이 INDEX의 `last-synced`를 올린다.

| 소스 경로 | 문서 |
|---|---|
| `backend/src/rtb/**` | 10 · 02 |
| `backend/src/campaign/repository/redis-campaign.cache.repository.ts` (매칭 인덱스 · spent) | 10 · 12 · 19 |
| `backend/src/campaign/scripts/**` (Lua) | 12 · 02 |
| `backend/src/campaign/campaign-cron.service.ts` | 11 · 02 |
| `backend/src/campaign/**` (그 외) | 11 |
| `backend/src/sdk/**` | 02 · 14 |
| `backend/src/cache/**` · `backend/src/redis/**` · `backend/src/queue/**` · `backend/src/worker/**` · `backend/src/worker.main.ts` | 12 · 02 |
| `backend/src/auth/**` · `backend/src/user/**` · `backend/src/advertiser/**` · `backend/src/publisher/**` | 13 |
| `backend/src/log/**` · `backend/src/bid-log/**` · `backend/src/metrics/**` · `backend/src/benchmark/**` | 14 |
| `backend/src/blog/**` · `backend/src/common/**` · `backend/src/payment/**` · `backend/src/image/**` · `backend/src/tag/**` · `backend/src/config/**` · `backend/src/types/**` | 15 |
| `backend/src/main.ts` · `backend/src/app.module.ts` | 01 |
| `backend/src/**/entities/**` · `mysql/**` | 19 |
| `frontend/**` | 20 |
| `sdk/**` | 30 |
| `docker-compose*.yml` · `nginx/**` · `redis/**` · `monitoring/**` · `certs/**` · `.github/workflows/**` · `backend/Dockerfile*` · 루트 `package.json` | 40 |
| 새 결정 · 실험 (wiki ADR · 리포트) | 90 |

## 4. 지금 알고 있어야 할 함정 Top 10

문서 곳곳의 트랩 중 실험 결과나 돈 흐름을 바로 틀리게 만드는 것만 모았다.

| # | 함정 | 문서 |
|---|---|---|
| 1 | 매시 정산이 진행 중인 선차감을 지운다 → 이후 환원이 한 번 더 빠질 수 있다 | [02](02-flow-ad-serving.md) §6 |
| 2 | fallback 캠페인은 선차감 없이 이기고 환원만 탄다 | [10](10-be-rtb.md) §7 |
| 3 | view의 `campaignId`를 클라이언트 값 그대로 믿는다 | [02](02-flow-ad-serving.md) §6 |
| 4 | 로그 테이블(BidLog · ViewLog)에 인덱스가 없고, 경매 응답 경로가 `auction_id` 풀스캔을 탄다 | [14](14-be-log-bidlog-metrics.md) §8 |
| 5 | Redis `allkeys-lru` — spent 원장 · 환원 정보 · BullMQ 키가 축출될 수 있다 | [40](40-infra.md) §7 |
| 6 | TTL 환원은 Pub/Sub — Worker가 꺼져 있으면 놓치고, 여러 대면 중복 환원 | [12](12-be-cache-redis-queue-worker.md) §7 |
| 7 | 캠페인 행이 트랜잭션 밖에서 저장된다 (롤백돼도 남음) | [11](11-be-campaign.md) §6 |
| 8 | 결제 없는 충전 API · `@Public` 정산 API | [13](13-be-auth-user-advertiser-publisher.md) §7 · [11](11-be-campaign.md) §6 |
| 9 | `/api/benchmark/spent`는 실캠페인 값을 바꿨다 되돌린다 — 측정 중 실제 변화가 사라진다 | [14](14-be-log-bidlog-metrics.md) §8 |
| 10 | `getAllCampaigns()` 10초 앱 캐시가 측정을 오염시킨다 | [12](12-be-cache-redis-queue-worker.md) §7 |

## 5. 갱신 규칙

- **구조가 바뀌면 고친다:** 모듈 · 파일 추가 · 삭제, 흐름 · 키 · 테이블 변경, 설계 계약 변경, 새로 찾은 함정. 함수 이름 변경 같은 건 안 고쳐도 된다.
- 고친 문서와 이 INDEX의 `last-synced`를 **그 작업의 기준 커밋**으로 올린다(날짜 포함).
- 설계 계약을 바꿨으면 wiki ADR 링크를 [90](90-history.md)에 추가한다.
- 문서 하나가 300줄을 넘으면 쪼갠다.
