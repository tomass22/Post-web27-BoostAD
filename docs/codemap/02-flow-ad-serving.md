# 02 · 핵심 흐름 — 광고 서빙과 예산 생명주기

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/rtb/**` · `backend/src/sdk/**` · `backend/src/cache/**` · `backend/src/worker/redis-ttl.worker.ts` · `backend/src/campaign/campaign-cron.service.ts` · `sdk/src/**`
> 모듈별 상세: [10-be-rtb.md](10-be-rtb.md) · [12-be-cache-redis-queue-worker.md](12-be-cache-redis-queue-worker.md) · [30-sdk.md](30-sdk.md)

---

## 1. 한 장 요약

블로그 독자 한 명이 글을 열면 **경매 1번 → 노출 1번 → (클릭 | 이탈 | 무응답)** 으로 끝난다.
돈은 **경매 시점에 Redis에서 먼저 잡아 두고(선차감)**, 클릭이 오면 확정, 안 오면 세 가지 경로 중 하나로 되돌린다(환원).
DB(MySQL)는 클릭 로그를 기준으로 cron이 맞춘다.

## 2. 시퀀스

```mermaid
sequenceDiagram
  autonumber
  participant SDK as 광고 SDK (블로그)
  participant API as API 서버
  participant R as Redis
  participant DB as MySQL
  participant W as Worker (TTL)

  SDK->>API: POST /api/sdk/decision {blogKey, postUrl, tags, behaviorScore, isHighIntent}
  API->>R: HGETALL rtb:match-index → 생존자 JSON.GET campaign:{id}
  API->>R: 후보마다 Lua increment spent (maxCpc)
  API->>R: 패배자 Lua decrement
  API->>R: SETEX auction:{auctionId} {blogId, cost} 15분
  API->>DB: BidLog saveMany (WIN/LOSS)
  API-->>SDK: {auctionId, winner campaign}

  SDK->>API: POST /api/sdk/campaign-view {auctionId, campaignId, ...}
  API->>R: GET auction:{auctionId} (없으면 404)
  API->>R: view 멱등 키 SET NX (postUrl+visitor+isHighIntent, 15분)
  API->>DB: ViewLog 저장 → viewId
  API->>R: rollback:view:{viewId} 15분 + 백업 30분
  API-->>SDK: {viewId}

  alt 클릭
    SDK->>API: POST /api/sdk/campaign-click {viewId}
    API->>R: rollback·백업 둘 다 없으면 무효(이미 환원됨)
    API->>R: click 멱등 키 SET NX 15분
    API->>DB: ClickLog 저장, campaign spent +cost (await 안 함), 퍼블리셔 잔액 +80%
    API->>R: rollback·백업 삭제 → 과금 확정
  else 이탈 (fetch keepalive)
    SDK->>API: POST /api/sdk/campaign-dismiss {viewId}
    API->>R: rollback 있으면 Lua decrement, rollback·백업 삭제
  else 무응답
    R-->>W: rollback:view:{viewId} 만료 이벤트 (__keyevent@0__:expired)
    W->>R: 백업 있으면 Lua decrement, 백업 삭제
  end
```

## 3. 예산 상태 전이

| 시점 | Redis `campaign:{id}.dailySpent/totalSpent` | MySQL `Campaign.daily_spent/total_spent` |
|---|---|---|
| 경매 (전 후보) | +maxCpc (Lua, 예산 초과면 후보 제외) | — |
| 경매 (패배자) | −maxCpc (Lua, 음수 방지) | — |
| 클릭 | 그대로 (선차감분이 확정됨) | +cost (`incrementSpent`, fire-and-forget) |
| 이탈 / 무응답 | −cost | — |
| 매시 정각 정산 | 오늘 ClickLog 합으로 **덮어씀** (다르면) | 같은 값으로 덮어씀 |
| 자정 | 0으로 리셋 (배치 잠금 중) | 0으로 리셋 |

- 퍼블리셔 수익: 클릭 1건마다 `floor(cost × 0.8)`를 블로그 주인(`PUBLISHER` 역할만) `balance`에 더한다 (`sdk.service.ts`).
- 광고주 크레딧: 캠페인 생성 시 `totalBudget`만큼 `User.balance`에서 미리 뺀다(비관적 잠금 트랜잭션). 삭제 시 `totalBudget − totalSpent`(Redis 값)를 돌려준다 → [11-be-campaign.md](11-be-campaign.md).

## 4. 일일 · 시간별 정산 (`campaign-cron.service.ts`)

| 주기 | 순서 | 쓰기 순서 |
|---|---|---|
| 자정 `scheduledDailyReconciliation` | ① 종료일 지난 캠페인 ENDED → ② 예산 소진 PAUSED → ③ 어제 ClickLog로 spent 보정 → ④ 일일 spent 리셋 → ⑤ 시작일 된 PENDING → ACTIVE → ⑥ 고아 이미지 정리(prod만) | ①② Redis 먼저(비딩 차단 우선) · ⑤ DB 먼저(PENDING은 Redis에 없을 수 있음) |
| 매시 정각 `hourlyReconciliation` | 오늘 ClickLog 보정 → 매칭 인덱스 전체 재구축 | DB → Redis |

- 보정·리셋은 10개씩 배치로 돌며, 배치 동안 대상 캠페인을 Redis에서 잠깐 `PAUSED`로 바꿔 비딩을 막는다(배치 잠금) → 끝나면 원래 `ACTIVE`로 되돌린다.
- cron은 `ScheduleModule`이 있는 **API 프로세스**(`app.module.ts`)에서만 돈다. Worker 프로세스에는 없다.

## 5. 현재 설계 계약 (불변 조건)

1. **비딩 경로의 진실은 Redis다.** 경매·예산 검증은 Redis만 본다. MySQL은 클릭 로그 기준 정산으로 따라온다 (Redis ≥ DB 방향의 일시 불일치를 허용).
2. **선차감 → 확정 또는 환원.** 선차감한 금액은 클릭(확정) · 이탈 · TTL 만료(환원) 중 정확히 하나로 끝나야 한다. rollback 정보와 백업을 지우는 것이 "처리 완료" 표시다.
3. **환원이 끝난 노출의 클릭은 과금하지 않는다.** rollback·백업이 둘 다 없으면 클릭을 무시한다 (`sdk.service.ts` `recordClick`).
4. **노출·클릭은 멱등이다.** view는 `postUrl + visitorId + isHighIntent`로 15분, click은 `viewId`로 15분 동안 한 번만 처리한다.

## 6. 숨겨진 트랩

- **매시 정산이 진행 중인 선차감을 지운다 (검토 필요).** 정산은 Redis `dailySpent`가 오늘 클릭 합과 **다르면** 클릭 합으로 덮어쓴다. 아직 클릭·환원이 안 끝난(15분 이내) 노출의 선차감분도 같이 사라진다. 그 뒤 해당 노출이 이탈·TTL로 환원되면 한 번 더 빠져서 실제 클릭보다 낮아질 수 있다 → 예산을 넘겨 노출될 여지. 코드상 판단이며 재현 측정은 아직 없다.
- **선차감분이 환원 경로 없이 남는 경우가 있다.** 경매 후 view가 안 오면(렌더 실패 등) rollback 정보가 만들어지지 않는다. 같은 독자·같은 글 재방문으로 view가 중복 처리되면 새 경매의 선차감분도 마찬가지다. 둘 다 다음 정산 때까지 예산을 잡고 있는다(과다 차감, 안전 방향).
- **fallback 낙찰은 선차감 없이 환원만 탄다** → [10-be-rtb.md](10-be-rtb.md) §7.
- **view의 `campaignId`는 클라이언트가 보낸 값을 그대로 쓴다.** `auction:{id}`에는 `{blogId, cost}`만 있고 campaignId는 DTO에서 온다(`sdk.service.ts` `recordView`). 다른 캠페인 id를 보내면 ViewLog · 클릭 · DB spent · 환원 대상이 그 캠페인으로 귀속된다. 경매 데이터에 winner id를 같이 넣고 대조하면 막힌다.
- **`auction:{id}`는 view 후에도 지우지 않는다**(`deleteAuctionData` 호출처 없음). 15분 동안 같은 auctionId로 visitor · postUrl만 바꿔 view를 여러 번 만들 수 있다.
- **Redis가 `allkeys-lru`다**(로컬 compose `REDIS_ARGS`). 메모리가 차면 `campaign:{id}`(당일 spent 원장) · rollback · 멱등 키 · BullMQ 키가 축출될 수 있다. 축출은 `expired` 이벤트를 내지 않아 환원도 일어나지 않는다. BullMQ는 `noeviction`을 요구한다. prod Redis 설정은 미확인.
- **동시 중복 클릭:** 중복으로 판정된 요청이 확정 요청보다 먼저 rollback 정보를 읽으면 decrement를 실행해, 확정될 클릭의 선차감을 되돌릴 수 있다(`sdk.service.ts` `recordClick` 중복 분기).
- **view 저장이 실패하면** 멱등 키 값이 `LOCK`인 채로 15분 남아 같은 독자는 그동안 409를 받는다.
- **TTL 환원은 Redis Pub/Sub(keyspace notification)에 기댄다.** Worker가 꺼져 있을 때 만료된 키는 환원되지 않는다(과다 차감 방향). 또 Worker를 여러 대 띄우면 같은 만료 이벤트를 모두 받는다 — 백업 조회와 삭제 사이가 원자적이지 않아 **중복 환원**이 가능하다. 구독 채널은 DB 0번 고정이다.
- **Worker가 기동 시 `CONFIG SET notify-keyspace-events Ex`를 실행한다.** CONFIG를 막는 관리형 Redis에서는 실패하고, 실패해도 앱은 계속 뜬다(TTL 환원만 조용히 꺼짐).
- **cron은 API 인스턴스마다 돈다.** API를 여러 대로 늘리면(L5) 자정·매시 정산이 중복 실행된다. 분산 락이나 단일 실행 주체가 필요하다.
- **클릭 시 DB spent 증가를 기다리지 않는다**(`sdk.service.ts:183`). 실패해도 클릭은 성공으로 응답하고, 정산이 보정한다.
- **배치 잠금 해제는 무조건 `ACTIVE`로 되돌린다.** 잠금 중에 사용자가 상태를 바꿔도 덮어쓸 수 있다.
