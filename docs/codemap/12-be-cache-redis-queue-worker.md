# 12 · BE — Redis · 캐시 · 큐 · Worker

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/redis/**` · `backend/src/cache/**` · `backend/src/queue/**` · `backend/src/worker/**` · `backend/src/worker.main.ts` · `backend/src/campaign/repository/redis-campaign.cache.repository.ts` · `backend/src/campaign/scripts/lua-script.ts`
> 전체 Redis 키 목록: [19-data-model.md](19-data-model.md) §Redis

---

## 1. 책임

| 모듈 | 책임 |
|---|---|
| `redis/` | 전역(`@Global`) ioredis 클라이언트 하나(`IOREDIS_CLIENT`). 재시도 `min(times×50, 2000)ms`, 종료 시 `quit` |
| `cache/` | 경매·노출 보조 데이터: 경매 데이터, view/click 멱등 키, 환원(rollback) 정보와 백업, OAuth state |
| `campaign/repository/redis-campaign.cache.repository.ts` | 캠페인 본문(RedisJSON) · spent Lua · 매칭 인덱스 → [10-be-rtb.md](10-be-rtb.md) §5 |
| `queue/` | BullMQ 연결과 큐 `embedding-queue` 등록 |
| `worker/` | **별도 프로세스**(`worker.main.ts` → `WorkerModule`): 임베딩 생성 Job 처리, TTL 만료 환원 |

## 2. 프로세스 구성

| 프로세스 | 진입점 | 들어 있는 것 |
|---|---|---|
| API | `src/main.ts` → `AppModule` | HTTP 전체, cron(`ScheduleModule`), ML 모델(요청 임베딩), 큐 **생산자** |
| Worker | `src/worker.main.ts` → `WorkerModule` (`createApplicationContext`, HTTP 없음) | `EmbeddingWorker`(큐 **소비자**), `RedisTTLWorker`, ML 모델(태그 임베딩) |

- 두 프로세스가 **각자 ML 모델을 메모리에 올린다.**
- 실행: `npm run start:dev`(API) / `npm run build && npm run start:worker`(Worker는 `dist/worker.main.js`를 실행)

## 3. 캐시 키와 TTL (`cache/repository/redis-cache.repository.ts`)

| 키 | 값 | TTL | 쓰는 곳 → 읽는 곳 |
|---|---|---|---|
| `auction:{auctionId}` | `{blogId, cost}` | 15분 | 경매 → view 기록 |
| `dedup:view:{intent}:post:{hash(postUrl)}:visitor:{visitorId}` | `LOCK` → viewId | 15분 | view 멱등 (`SET NX PX`) |
| `dedup:click:view:{viewId}` | `1` | 15분 | click 멱등 (`SET NX PX`) |
| `rollback:view:{viewId}` | `{campaignId, cost, createdAt}` | 15분 | view → click(삭제) · dismiss(환원) · **만료 이벤트로 Worker 환원 트리거** |
| `backup:rollback:view:{viewId}` | 위와 같음 | 30분 | Worker가 만료 후 읽는 원본. click·dismiss가 같이 삭제 |
| `oauth:state:{state}` | OAuth state | 호출자 지정 | 로그인 → [13-be-auth-user-advertiser-publisher.md](13-be-auth-user-advertiser-publisher.md) |

**왜 rollback 키가 둘인가:** 만료 이벤트는 키 이름만 알려 주고 값은 이미 사라진 뒤다. 그래서 같은 내용을 더 긴 TTL(30분)의 백업 키에 두고, Worker는 만료된 키 이름에서 viewId를 뽑아 백업을 읽는다.

## 4. spent Lua (`campaign/scripts/lua-script.ts`)

| 스크립트 | 입력 | 반환 |
|---|---|---|
| `REDIS_INCREMENT_SPENT_SCRIPT` | `KEYS[1]=campaign:{id}`, cpc, dailyBudget, totalBudget(`"null"` 가능) | `1` 성공 · `0` 일일 예산 초과 · `-1` 총 예산 초과 · `-99` 캠페인 없음 |
| `REDIS_DECREMENT_SPENT_SCRIPT` | `KEYS[1]`, cpc | `1` 성공 · `0`/`-1` 음수가 될 뻔해 거부 · `-99` 없음 |

- 검증과 `JSON.NUMINCRBY` 두 번(daily·total)이 **한 스크립트 안**에서 일어난다 → 원자적.
- `JSON.GET`이 `"[50000]"`처럼 배열 문자열을 돌려줘서 `%[(%d+)%]`로 숫자를 뽑는다 → **정수만** 파싱된다(소수 금액 불가).

## 5. 큐 · Worker

| Job | 큐 | 생산자 | 소비자 | 하는 일 |
|---|---|---|---|---|
| `generate-campaign-embedding` `{campaignId}` | `embedding-queue` | `campaign.service.ts`: 부팅 로딩(`ml.model.ready` 이벤트 후, jobId 고정·재시도 3회) · 생성 · 태그 변경 시 | `worker/embedding.worker.ts` | Redis에서 캠페인 태그 읽기 → 태그별 임베딩 → `embeddingTags` 저장(매칭 인덱스 `hasEmbedding` 갱신) |

- `queue.type.ts`에 `BlogEmbeddingJobData` 타입이 있지만 처리하는 Job은 캠페인 임베딩뿐이다.
- **TTL Worker** (`worker/redis-ttl.worker.ts`): 기동 시 `CONFIG SET notify-keyspace-events Ex` → `__keyevent@0__:expired` 구독 → `rollback:view:{숫자}`만 처리 → 백업이 있으면 decrement 후 백업 삭제.

## 6. 현재 설계 계약 (불변 조건)

1. **캠페인 캐시 쓰기는 저장소 메서드로만 한다** — 매칭 인덱스 동기화가 그 안에 있다.
2. **spent 변경은 Lua(또는 `JSON.NUMINCRBY`)로만 한다.** 본문 전체를 읽고 다시 쓰는 경로(`saveCampaignCacheById`)는 정산 cron처럼 배치 잠금 안에서만 쓴다.
3. **처리 완료 = rollback·백업 키 삭제.** 클릭·이탈·Worker 중 먼저 처리한 쪽이 지운다.

## 7. 숨겨진 트랩

- **`campaign:{id}` TTL은 24시간이고, TTL을 다시 거는 곳은 `saveCampaignCacheById`뿐이다.** 부분 갱신(`JSON.SET $.field`)·Lua는 TTL을 늘리지 않는다. 코드상으로는 마지막 전체 저장(생성 · 부팅 로딩 · 정산 보정) 후 24시간이 지나면 키가 사라져 비딩에서 빠지고, 매칭 인덱스에는 고아 field가 남는다(다음 재구축 때 정리). 서버 재시작 시 전체 재로딩으로 복구된다. 운영에서 재현 확인은 아직 없다.
- **`getAllCampaigns()`는 프로세스 메모리에 10초 캐시**하고 같은 순간의 중복 호출을 하나로 묶는다(in-flight 공유). 비딩 경로에서는 더 이상 쓰지 않지만 cron과 매칭 인덱스 재구축이 이걸 쓴다. 측정할 때 이 캐시 때문에 Redis를 안 칠 수 있다(wiki L1 Cold Start 분석).
- **Worker는 Pub/Sub이라 꺼져 있던 동안의 만료는 놓친다.** 여러 대면 중복 환원 가능 → [02-flow-ad-serving.md](02-flow-ad-serving.md) §6.
- **Redis 기본 포트가 16379다** (`REDIS_PORT` 기본값, 로컬 compose 매핑). 6379로 생각하고 접속하면 안 붙는다.
- BullMQ는 `REDIS_HOST`·`REDIS_PORT`만 쓴다. 비밀번호·TLS 설정이 없다.
