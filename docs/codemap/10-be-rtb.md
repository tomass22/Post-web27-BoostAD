# 10 · BE — RTB 입찰 엔진

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/rtb/**` · 매칭 인덱스: `backend/src/campaign/repository/redis-campaign.cache.repository.ts`
> 함께 볼 문서: [02-flow-ad-serving.md](02-flow-ad-serving.md)(예산 생명주기) · [11-be-campaign.md](11-be-campaign.md) · [12-be-cache-redis-queue-worker.md](12-be-cache-redis-queue-worker.md)

---

## 1. 책임

블로그 글 하나가 열릴 때(`POST /api/sdk/decision`) **어떤 캠페인 광고를 보여 줄지 한 번의 경매로 정한다.**
후보 찾기(Matcher) → 예산 선차감 → 점수(Scorer) → 우승자 선정(Selector) → 패배자 환원 → 경매 데이터·입찰 로그 기록.

## 2. 구성 — 단계마다 교체 가능한 추상 클래스

`rtb.module.ts`가 추상 클래스에 구현을 꽂는다. 단계를 바꾸는 실험은 **구현 클래스만 갈아 끼우면** 된다.

| 단계 | 추상 (`*.interface.ts`) | 현재 구현 | 하는 일 |
|---|---|---|---|
| 후보 찾기 | `Matcher` | `matchers/xenova.matcher.ts` `TransformerMatcher` | 매칭 인덱스로 자격 필터 → 생존자 본문 조회 → 태그별 임베딩 유사도 |
| 점수 | `Scorer` | `scorers/xenova.scorer.ts` `TransformerScorer` | `score = maxCpc × 0.3 + similarity × 100 × 0.7` |
| 선정 | `CampaignSelector` | `selectors/prototype.selector.ts` | 점수 내림차순 → 동점이면 `maxCpc` → 그래도 같으면 랜덤 |
| 임베딩 | `MLEngine` | `ml/xenova-mlEngine.ts` | `Xenova/all-MiniLM-L6-v2`(384차원), mean pooling + normalize |

- `matchers/xenova.matcher.backup`은 매칭 인덱스 도입 전 버전이다(빌드 대상 아님).
- 오케스트레이션: `rtb.service.ts` `runAuction()` · HTTP: `rtb.controller.ts`

## 3. 경매 흐름 (`RTBService.runAuction`)

```mermaid
flowchart TD
  A["POST /api/sdk/decision<br/>BlogKeyValidationGuard: blogKey·postUrl 도메인 검증, visitor_id 쿠키"] --> B["Matcher.findCandidatesByTags"]
  B --> B1["① HGETALL rtb:match-index (경량, 1왕복)"]
  B1 --> B2["② 자격 필터: deletedAt 없음 · ACTIVE · start ≤ now < end · hasEmbedding · isHighIntent 일치"]
  B2 --> B3["③ 생존자만 pipeline JSON.GET campaign:{id}"]
  B3 --> B4["④ 요청 임베딩 1회 → 캠페인 태그별 유사도 → 0.3 이상만"]
  B4 --> C["예산 선차감: 후보마다 Lua increment (maxCpc)<br/>실패한 후보는 제외"]
  C --> D{"후보 0개?"}
  D -- 예 --> D1["fallback 캠페인 (하드코딩 id)<br/>⚠️ 선차감 없음"]
  D -- 아니오 --> E["Scorer → Selector"]
  D1 --> E
  E --> F["패배자 Lua decrement (환원)"]
  F --> G["auction:{auctionId} = {blogId, cost=winner.maxCpc} (TTL 15분)"]
  G --> H["BidLog saveMany (WIN/LOSS) → 저장분 재조회 → SSE emitBidCreated"]
  H --> I["응답: auctionId + winner 캠페인만 (DTO @Expose)"]
```

- **1가격 경매다.** 낙찰가는 우승자의 `maxCpc` 그대로다(2등 가격 아님).
- 예산 선차감과 환원은 `p-limit(10)` 동시성으로 돈다.
- 응답 DTO(`rtb-response.dto.ts`)는 `@Expose` 필드만 내보낸다. `candidates`는 응답에 포함되지 않는다(서버 로그에만).
- 실패하면 예외 대신 `status: 'error', data: null`로 200 응답한다(`rtb.service.ts` catch).

## 4. 매칭 점수 (`TransformerMatcher.scoreCampaignByTags`)

캠페인의 **태그 각각**을 요청 텍스트(요청 태그를 공백으로 이은 문장)와 비교한다.

| 요소 | 계산 | 가중치 |
|---|---|---|
| `S_top` | 태그별 유사도 상위 3개 가중 평균 (0.5 / 0.3 / 0.2, 가중치 합으로 정규화) | 0.70 |
| `S_cov` | 유사도 ≥ 0.45 태그 수 ÷ 2 (2개면 포화) | 0.25 |
| `S_exact` | 문자열·토큰 일치(`mysql` → `my`+`sql` 분해 포함) | 0.05 |

- 최종 유사도 0.3 미만은 후보에서 뺀다 (`SIMILARITY_THRESHOLD`).
- 태그 임베딩은 Worker가 `campaign:{id}.embeddingTags`에 미리 넣어 둔다. 없으면 즉석 계산 후 **프로세스 메모리 Map**에 캐시한다(만료 없음).
- 코사인 유사도는 정규화 벡터의 내적을 0~1로 자른 값이다 (`xenova-mlEngine.ts` `calculateSimilarity`).

## 5. 매칭 인덱스 `rtb:match-index` (Hash)

| 항목 | 내용 |
|---|---|
| field / value | 캠페인 id / `{status, isHighIntent, deletedAt, startDate, endDate, hasEmbedding}` JSON (약 152B) |
| 왜 | 본문(`campaign:{id}`)의 99.3%가 임베딩 벡터다. 자격 필터에 필요한 필드만 따로 둬서 SCAN + 전수 GET·파싱을 없앴다 (56.8ms → 6.97ms, wiki L1 ADR) |
| 키 위치 | `campaign:` 밖(`rtb:`)에 둔다. `getAllCampaigns()`의 `SCAN campaign:*`에 걸리면 `JSON.GET` WRONGTYPE이 난다 |
| 증분 동기화 | 캠페인 캐시를 바꾸는 저장소 메서드 안에 **캡슐화**돼 있다: `saveCampaignCacheById`(set) · `updateCampaignWithoutCachedById`(부분 patch) · `updateCampaignStatus` · `deleteCampaignEmbeddingById` · `updateCampaignEmbeddingTags` · `deleteCampaignCacheById`(HDEL) |
| 전체 재구축 | 부팅 시(`onApplicationBootstrap` — 저장소를 쓰는 **API와 Worker 프로세스 둘 다**) + 매시 정각 cron(`hourlyReconciliation`, API만) + 수동 `POST /api/benchmark/rebuild-index` |
| 실패 처리 | patch 실패는 경고만 남긴다. 최종 방어선은 spent Lua 검증과 매시 재구축이다 |

## 6. 현재 설계 계약 (불변 조건)

> 더 나은 구조로 바꿀 수 있다. 다만 아래를 깨는 변경은 **설계 변경**이므로 ADR과 실험 근거를 남긴다.

1. **캠페인 캐시(`campaign:{id}`)를 바꾸는 모든 경로는 매칭 인덱스도 같이 바꾼다.** 새 쓰기 경로를 저장소 밖에 만들면 인덱스와 본문이 어긋난다 (`redis-campaign.cache.repository.ts` 각 메서드).
2. **예산은 낙찰 전에 Lua로 원자 선차감한다.** 검증과 증가가 한 스크립트 안에 있어야 동시 비딩에서 초과가 안 난다 (`campaign/scripts/lua-script.ts`). 비원자 증가는 동시 200·예산 50에서 200건 차감(wiki L1-2).
3. **패배자는 반드시 환원한다.** 환원 실패는 "과다 차감" 방향이라 안전 쪽이고, 정산 cron이 보정한다.
4. **매칭 인덱스 키는 `campaign:*` 네임스페이스 밖에 둔다.**
5. **자격 규칙(ACTIVE · 날짜 · deletedAt · hasEmbedding · isHighIntent 일치)은 매처 한 곳에만 있다.** 본문 기반 필터(`rtb.service.ts`의 주석 처리된 `filterEligibleCampaigns`)는 죽은 코드다.

## 7. 숨겨진 트랩

- **fallback 낙찰은 선차감 없이 이뤄진다.** 후보가 0개면 하드코딩된 `FALLBACK_CAMPAIGN_ID`(`rtb.service.ts:23`)를 선차감 단계 뒤에 붙인다. 그런데 이후 view → dismiss / TTL 만료 환원은 `cost`만큼 decrement한다. 차감한 적 없는 금액을 되돌리게 되어, 그 캠페인의 다른 정상 예약분이 풀릴 수 있다 (Lua가 음수만 막는다).
- **`isHighIntent`는 "일치"다.** 고의도 캠페인은 고의도 요청에만, 일반 캠페인은 일반 요청에만 나간다(포함 관계 아님).
- **ML 모델이 준비되기 전에는 후보가 항상 0개**다 → 부팅 직후 요청은 모두 fallback으로 간다 (`xenova.matcher.ts:50`).
- **요청 임베딩은 매 요청 계산한다.** 부하 시 CPU-bound 병목이다 (RPS 약 110 천장, wiki L1 벤치마크). 다음 실험 후보: 요청 임베딩 캐싱.
- **재구축은 원자적이지 않다.** `rebuildMatchIndex`는 `DEL` 후 `HSET`을 파이프라인으로 보낸다(MULTI 아님). 그 사이 읽은 요청은 빈/부분 인덱스를 볼 수 있다. 또 재구축 원본인 `getAllCampaigns()`는 프로세스 메모리에 10초 캐시돼 있어 최대 10초 전 상태로 덮을 수 있다.
- **patch는 read-modify-write**(`HGET` → `HSET`)라 같은 캠페인에 동시 patch가 오면 한쪽이 사라질 수 있다. 매시 재구축이 보정한다.
- **입찰 로그 후 SSE 발행은 순차 `await`**다 (`rtb.service.ts:115-122`). 행마다 BidLog · Campaign · Blog · 낙찰가 조회 4쿼리가 나가고, BidLog에는 `auction_id` 인덱스가 없다 → 후보 수 × 풀스캔이 경매 응답 경로에 있다 ([14](14-be-log-bidlog-metrics.md) §6).
- 매칭 인덱스 타입 주석에는 `campaign:match-index`라고 적혀 있지만 실제 키는 `rtb:match-index`다 (`campaign.types.ts`).
