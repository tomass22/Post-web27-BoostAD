# 14 · BE — 로그 · 입찰 로그 · 메트릭 · 벤치마크

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/log/**` · `backend/src/bid-log/**` · `backend/src/metrics/**` · `backend/src/benchmark/**` · `backend/src/sdk/**`
> 노출 · 클릭 · 이탈의 돈 흐름은 [02-flow-ad-serving.md](02-flow-ad-serving.md). 이 문서는 **기록과 측정**을 다룬다.

---

## 1. 책임

| 모듈 | 책임 | HTTP |
|---|---|---|
| `sdk/` | SDK의 노출 · 클릭 · 이탈 수신 → 로그 저장 · 멱등 · 환원 · 퍼블리셔 수익 | `POST /api/sdk/campaign-{view,click,dismiss}` |
| `log/` | `ViewLog` · `ClickLog` 저장과 집계 쿼리 (`LogRepository` → `TypeOrmLogRepository`) | 없음 |
| `bid-log/` | 경매 후보 전원의 `BidLog`(WIN/LOSS) 저장, 광고주 실시간 입찰 조회, SSE | `/api/advertiser/bids/*` |
| `metrics/` | prom-client 메트릭, 전역 HTTP 인터셉터 | `GET /api/metrics` |
| `benchmark/` | L1 실험용 측정 엔드포인트 | `/api/benchmark/*` |

## 2. sdk 모듈 (`sdk.controller.ts`, `sdk.service.ts`)

- 세 엔드포인트 모두 `@Public` + `BlogKeyValidationGuard`(blogKey 등록 여부 + `postUrl` 도메인 일치) → [15](15-be-etc.md) §1.
- view · click은 `visitor_id` 쿠키가 없으면 400이다. 쿠키는 `POST /api/sdk/decision`(`rtb.controller.ts`)이 처음 준다(httpOnly · Secure · SameSite=None · 1년).
- dismiss는 204, 본문 없음.
- 클릭 시: ClickLog 저장 → rollback · 백업 삭제(과금 확정) → MySQL `incrementSpent`(**await 안 함**) → 블로그 주인이 PUBLISHER면 `balance += floor(cost × 0.8)`.

## 3. log 모듈 — 누가 무엇을 읽나

| 소비자 | 용도 |
|---|---|
| `SdkService` | view · click 쓰기, view 존재 확인, cost 조회 |
| `CampaignCronService` | 정산 집계 `aggregateClicksByDate` · `aggregateTotalClicksByCampaign` (ClickLog ⋈ ViewLog.cost) |
| `TypeOrmCampaignRepository` | 캠페인 목록의 view · click 수 (GROUP BY) |
| `CampaignService` | 클릭 내역 (ClickLog ⋈ ViewLog ⋈ Blog) |
| `AdvertiserService` | 대시보드: **두 로그 테이블 전체 로드** |
| `PublisherService` | 수익 집계 — 저장소를 거치지 않고 엔티티 Repository를 직접 쓴다 |

## 4. bid-log 모듈

| Method | Path | 비고 |
|---|---|---|
| GET | `/api/advertiser/bids/realtime?limit&offset&startDate&endDate&campaignIds` | JWT, 역할 검사 없음. `limit` 기본 3, 상한 없음. Campaign JOIN으로 소유자 필터 |
| GET (SSE) | `/api/advertiser/bids/stream` | 프로세스 내 EventEmitter 채널 `bid.created.{userId}` |

- **쓰기:** `RTBService.runAuction` → `saveMany`(WIN 1 + LOSS 나머지, `reason`은 항상 `''`) → `findByAuctionId` → 행마다 순차 `emitBidCreated`(BidLog · Campaign · Blog · 낙찰가 4쿼리).
- **낙찰가(winAmount):** 같은 auction의 WIN 행 `bid_price` = 우승자 maxCpc.
- **읽기:** 목록 후 행마다 campaign · blog · winAmount 조회(N+1, 코드에 TODO).

## 5. metrics 모듈 (`metrics.service.ts`, `http-metrics.interceptor.ts`)

| 메트릭 | 타입 | 라벨 |
|---|---|---|
| `boostad_http_requests_total` | Counter | method, route, status_code |
| `boostad_http_request_duration_seconds` | Histogram (5ms ~ 5s, 10버킷) | 위와 같음 |
| `boostad_sse_connections` | Gauge | stream (`bidlog`) |
| `boostad_http_in_flight_requests` | Gauge | — |
| `boostad_backend_*` | 기본 메트릭 | `service="backend"` |

- `HttpMetricsInterceptor`가 `APP_INTERCEPTOR`로 전역 등록된다. route 라벨은 경로 패턴(`req.route.path`)이라 카디널리티가 묶여 있다.
- 제외 경로: `/api/metrics`, `/healthz`, `/api/advertiser/bids/stream`.
- Prometheus는 nginx 경유 `:80/api/metrics`를 긁는다 → [40-infra.md](40-infra.md) §4.
- **Worker 프로세스는 메트릭을 내보내지 않는다.** 임베딩 처리 시간 · 큐 길이 · TTL 환원 수가 안 보인다.

## 6. benchmark 엔드포인트 (`/api/benchmark/*`)

모두 `@Public`이고 환경별 차단이 없다. 실패해도 **200 + `success:false`**로 응답한다(에러율 지표에 안 잡힘).

| Method · Path | 측정 내용 | 데이터 변경 |
|---|---|---|
| GET `/run?iterations(1–10)&tags` | 누적 3단계: ① MySQL + 매번 추론 ② Redis `getAllCampaigns` + 매번 추론 ③ Redis + 미리 계산한 `embeddingTags`. 단계별 fetch · embedding · score · total ms | 없음 (CPU 많이 씀) |
| GET `/fetch?iterations(1–20)` | 조회만: MySQL `getAll` vs 앱 캐시를 우회한 raw `SCAN`+`JSON.GET` vs `getAllCampaigns`(앱 캐시) | 없음 |
| GET `/parse?iterations(1–30)` | 조회 비용 분해: 전체 GET+parse / parse 생략 / 경량 필드만 + 캠페인당 바이트 | 없음 |
| GET `/spent?latencyCalls&concurrency&cpc&budgetAllows` | spent 차감: 단건 지연(MySQL 조건부 UPDATE vs Redis Lua, avg/p50/p99/max), 동시성 정합성 · 처리량(Lua / MySQL atomic / MySQL naive) | **있음** — 실캠페인 1개의 MySQL 예산 · spent와 Redis spent. `finally`에서 스냅샷으로 되돌림 |
| POST `/rebuild-index` | 측정 아님. 매칭 인덱스 재구축 | **있음** |
| GET `/health` | 고정 응답 (`mlEngineReady: true` 하드코딩) | 없음 |

- 이 엔드포인트들의 결과가 wiki L1 리포트의 수치 근거다 → [90-history.md](90-history.md).
- 부하테스트는 `backend/benchmark/load-test.js`(autocannon, `npm run load-test`)이고 k6로 옮길 예정이다(#17).

## 7. 현재 설계 계약 (불변 조건)

1. **과금 단가는 우승자 maxCpc(1가격)다.** `ViewLog.cost` 엔티티 주석의 "2nd price"는 틀린 설명이다.
2. **정산의 단일 진실은 `ClickLog ⋈ ViewLog.cost`다.** Redis · MySQL의 spent는 이 값으로 덮인다.
3. **view 1건은 클릭 · 이탈 · TTL 중 정확히 하나로 끝난다.** 판단 기준은 rollback · 백업 키의 존재다.
4. **멱등은 Redis만 보장한다.** `(postUrl, visitorId, intent)`당 15분에 ViewLog 1건, viewId당 ClickLog 1건. DB 제약은 없다.
5. **로그 테이블은 의도적으로 FK 없이 논리 참조**를 쓴다(쓰기 경로 부담 감소). 실제 FK는 `ClickLog.view_id → ViewLog`뿐이다.
6. **SSE는 캠페인 소유자 userId 채널로만** 발행한다.

## 8. 숨겨진 트랩

**성능 (L1 · 대용량 실험의 출발점)**
- **`BidLog` · `ViewLog`에 PK 말고 인덱스가 없다** (`mysql/init/00_generate_tables.sql`). 경매마다 `findByAuctionId` 1번 + `findWinAmountByAuctionId` N번이 풀스캔이다. 로그가 쌓일수록 `/api/sdk/decision` 응답이 느려진다.
- 광고주 대시보드: ViewLog · ClickLog 통째 로드 + 클릭마다 `getViewLog`(N+1), 이걸 두 번 → [13](13-be-auth-user-advertiser-publisher.md) §7.
- 클릭 내역은 같은 3-way JOIN을 count용 · 페이지용으로 두 번 실행한다.
- `BidLog`의 "TTL 적용" 주석과 달리 삭제 · 파티셔닝 작업이 없다 → 무한히 쌓인다.

**정합성**
- 클릭 시 MySQL `incrementSpent`는 await도 catch도 없다(`sdk.service.ts:183`). 내부는 조건 없는 `UPDATE ... + amount` 두 문장(한 트랜잭션 아님). 프로세스에 `unhandledRejection` 핸들러가 없어서 DB 오류 시 프로세스가 죽을 수 있다(Node 24 기본 동작, 실측 미확인).
- `ClickLog.view_id`에 UNIQUE가 없다. Redis 멱등 키가 사라지면(LRU 축출 등) 중복 클릭이 DB에 들어간다.
- `ViewLog.post_url`은 varchar(255), `BidLog.post_url`은 varchar(500)이다. 긴 URL이면 view INSERT가 실패할 수 있다.
- 정산 집계 `aggregateClicksByDate`는 Node 로컬 TZ로 `setHours`를 한다. TypeORM은 `+09:00`, prod 컨테이너는 TZ 설정이 없다 → 하루 경계가 9시간 어긋날 수 있다(미확인).

**SSE · 다중 인스턴스 (L3 · L5)**
- EventEmitter가 프로세스 안에만 있다. API를 여러 대로 늘리면 **다른 인스턴스에서 열린 경매 이벤트를 못 받는다**(Redis Pub/Sub 등 필요).
- heartbeat가 없고 nginx `/api/`는 `proxy_read_timeout 60s` · 버퍼링 켜짐 → 이벤트가 버퍼에 묶이거나 60초 무활동에 끊길 수 있다. 프론트는 끊기면 재연결하지 않는다([20](20-frontend.md) §7).
- 캠페인을 못 찾으면 `bid.created.0` 채널로 발행한다.

**benchmark**
- **`/spent`는 실캠페인을 쓴다.** Redis 순서상 MySQL에도 있는 첫 캠페인을 고르며 상태를 보지 않는다(ACTIVE 실캠페인일 수 있음). 측정 중 실제 경매 · 클릭이 같은 키를 건드리면 결과가 오염되고, 그 사이 실제 spent 변화는 원복 때 스냅샷으로 **덮여 사라진다**. 동시 호출 잠금이 없고 프로세스가 죽으면 원복되지 않는다. → 실험은 전용 캠페인 · 전용 DB에서 할 것.
- `/spent?concurrency=1000`은 MySQL UPDATE를 동시에 쏴서 커넥션 풀을 포화시켜 API 전체를 느리게 만들 수 있다.
- `/run`의 ②③ fetch ms는 `getAllCampaigns` 10초 앱 캐시 때문에 Redis 왕복이 아닐 수 있다 — `/fetch`가 따로 있는 이유다(wiki L1 Cold Start 분석).
- `/run`은 API 프로세스 안에서 임베딩 추론을 수십 ~ 수백 번 해서 실트래픽과 CPU를 다툰다.
- `/api/metrics` · `/api/benchmark/*`가 `@Public`이고 nginx가 `/api/`를 통째로 넘긴다 → 운영 도메인에서 외부 호출이 된다.
- 인터셉터의 `/healthz` 제외 분기는 실제로 안 탄다(nginx가 직접 응답).
