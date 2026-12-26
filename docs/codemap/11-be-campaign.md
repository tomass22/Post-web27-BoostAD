# 11 · BE — 캠페인 (CRUD · 크레딧 · 정산 cron)

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/campaign/**` (`repository/redis-campaign.cache.repository.ts`와 `scripts/lua-script.ts`의 내부는 [12](12-be-cache-redis-queue-worker.md), 매칭 인덱스는 [10](10-be-rtb.md))
> 정산 cron의 순서와 예산 흐름: [02-flow-ad-serving.md](02-flow-ad-serving.md) §4

---

## 1. 책임

광고주 캠페인의 생성 · 조회 · 수정 · 삭제와 그에 따른 **크레딧 차감 · 환불**, 대시보드용 통계를 맡는다.
DB 변경을 Redis 캠페인 캐시와 임베딩 큐로 전파하고, 매일 · 매시 정산 cron을 돌린다.

## 2. 파일

| 파일 | 역할 |
|---|---|
| `campaign.controller.ts` | REST 엔드포인트 |
| `campaign.service.ts` | 생성 · 수정 · 삭제 트랜잭션, Redis 동기화, 임베딩 Job 등록, `ml.model.ready` 때 전체 로딩 |
| `campaign-cron.service.ts` | 자정 정산 · 매시 정산 · 수동 리셋 · 일회성 spent 마이그레이션 |
| `entities/campaign.entity.ts` | `Campaign`(PK UUID varchar, soft delete) · `CampaignTag`(M:N Tag) |
| `repository/typeorm-campaign.repository.ts` | MySQL 구현. 로그 집계는 `LogRepository`에 위임 |
| `repository/*.interface.ts` | 추상 클래스 (`CampaignRepository`, `CampaignCacheRepository`) |
| `dto/*` | 생성 · 수정 · 목록 입력 검증 |
| `types/campaign.types.ts` | `CachedCampaign`, `CampaignMatchIndexEntry` 등 |

## 3. API

| Method | Path | 인증 | 비고 |
|---|---|---|---|
| POST | `/api/campaigns` | JWT | 생성 |
| GET | `/api/campaigns?status&sortBy&order&limit&offset` | JWT | 목록 + 노출 · 클릭 · CTR 통계 |
| GET | `/api/campaigns/:id` | JWT | DB 직접 조회 (userId로 소유권) |
| GET | `/api/campaigns/:id/click-history` | JWT | 소유권은 Redis 캐시로 확인 |
| PUT | `/api/campaigns/:id` | JWT | 수정 · 예산 증액 · 일시정지/재개 모두 여기 |
| DELETE | `/api/campaigns/:id` | JWT | soft delete + 남은 예산 환불 |
| POST | `/api/campaigns/manual-reset` | **@Public** | 상태 정리 + 일일 예산 리셋 |
| POST | `/api/campaigns/migrate-spent` | **@Public** | ClickLog 전체로 spent 재계산 (일회용) |

- 캠페인 API에는 역할 검사가 없다. PUBLISHER도 캠페인을 만들 수 있다.

## 4. 핵심 흐름

### 생성 (`createCampaign`)
1. 예산 검증(트랜잭션 밖 1차): `maxCpc ≤ dailyBudget ≤ totalBudget ≤ 잔액`.
2. 태그 이름 → id (`common/constants.ts` `AVAILABLE_TAGS`). 없는 이름이면 400.
3. 시작일이 오늘 이하면 `ACTIVE`, 아니면 `PENDING`.
4. 트랜잭션: 캠페인 저장 → `User`를 `pessimistic_write`로 잠그고 잔액 재확인(2차) → 차감 → `CreditHistory(WITHDRAW, balanceAfter)` → Redis `saveCampaignCacheById` → 임베딩 Job 등록.

### 수정 (`updateCampaign`)
1. Redis에서 캠페인 조회 → **Redis 상태를 먼저 `PAUSED`로 바꿔 비딩을 멈춘다.**
2. 소유권 · 종료일 · 예산 검증.
3. 트랜잭션: 총예산 **증액분만** 잠금 후 차감(감액은 400) → 필드 · 태그 저장.
4. 태그가 바뀌었으면 임베딩 삭제 후 Job 재등록.
5. `updateCampaignWithoutCachedById`로 Redis 동기화 — **spent 필드는 덮지 않는다**(Lua가 관리).
6. 예외면 Redis 상태를 원래대로 되돌린다.

### 삭제 (`deleteCampaign`)
Redis `PAUSED` → 소유권 확인 → **Redis 먼저 삭제**(비딩 중단) → 트랜잭션: soft delete + `totalBudget − totalSpent(Redis 값)` 환불(`CHARGE` 기록).

### 부팅 로딩
`ml.model.ready` 이벤트(`rtb/ml/xenova-mlEngine.ts`) → DB 전체 캠페인을 Redis에 저장 + 임베딩 Job(`jobId: campaign-embedding-{id}`, `attempts: 3`). **ML 모델 로딩이 실패하면 캐시 워밍도 일어나지 않는다.**

## 5. 현재 설계 계약 (불변 조건)

1. **광고주 잔액이 바뀌면** `User` 비관적 잠금 → balance 갱신 → `CreditHistory(balanceAfter)` 기록을 **한 트랜잭션**에서 한다 (생성 · 증액 · 삭제 환불, advertiser 충전, user 웰컴 크레딧).
2. **수정 · 삭제는 "Redis PAUSE → DB 변경 → Redis 동기화"** 순서다. DB가 바뀌는 동안 낡은 캐시로 입찰이 나가지 않게 한다.
3. **Redis 캠페인 캐시의 spent는 Lua · 정산만 쓴다.** 수정 경로는 spent를 뺀 필드만 동기화한다.
4. **총예산은 감액할 수 없다.** (선차감된 금액과 환불 계산이 꼬이지 않게)

## 6. 숨겨진 트랩

**정합성**
- **캠페인 행이 트랜잭션 밖에서 저장된다.** `campaignRepository.create()` · `delete()`가 트랜잭션 `manager`가 아니라 주입된 Repository를 쓴다(`typeorm-campaign.repository.ts` `create`). 잔액 부족 · Redis · 큐 실패로 롤백돼도 **차감 없는 Campaign 행이 남고**, 다음 부팅 로딩 때 Redis에 올라가 입찰에 참여할 수 있다.
- Redis 쓰기와 큐 등록이 커밋 **전**에 실행된다 → 커밋 실패 시 Redis에 유령 캠페인.
- 삭제 환불이 실패해도 Redis 삭제와 soft delete는 이미 끝났다(환불 누락).
- 수정 후 Redis 동기화가 실패하면 DB는 커밋됐고 catch는 status만 되돌린다 → 나머지 필드는 Redis에서 낡은 채로 남는다.
- **소유권 검사 전에 PAUSE한다.** 남의 캠페인에 PUT/DELETE하면 403을 던지기 전에 상태를 **무조건 `ACTIVE`로** 되돌린다(`campaign.service.ts:254-261`, `:530-535`) → 남의 PAUSED · PENDING · ENDED 캠페인이 Redis에서 ACTIVE가 될 수 있다.
- 태그 검증이 `try` 밖에 있어서 잘못된 태그로 PUT하면 400과 함께 **Redis 상태가 PAUSED로 고착**된다.
- 소유권 확인 · 수정 · 삭제 · click-history가 Redis에만 기댄다. 캐시 키가 사라지면(24h TTL, [12](12-be-cache-redis-queue-worker.md) §7) DB에 있는 캠페인도 404다.
- **태그 116–123은 시드에 없다.** `AVAILABLE_TAGS`는 1–123인데 `mysql/init/01_Tag.sql`은 1–115다. 검증은 통과하고 `tagRepo.find(In(ids))`가 조용히 빠뜨려 태그 없이 저장된다 → 임베딩 Job이 "태그 없음"으로 끝나 매칭에 영영 안 걸린다.

**보안 (실험실 전제라도 알고 있을 것)**
- `manual-reset`, `migrate-spent`가 `@Public`이라 누구나 일일 예산 리셋 · spent 재계산을 실행할 수 있다. 부하테스트 하네스가 이걸 쓰는지 확인하고 바꿀 것.
- 목록 · click-history의 `limit`에 상한이 없다.

**규칙 불일치**
- 생성은 `maxCpc ≥ 100`, `dailyBudget ≥ 3000`인데 수정 DTO는 둘 다 `Min(0)`이다.
- 날짜: 생성은 `start > end`만 거부(같은 날 허용), 수정은 `end <= start` 거부이고 ISO 문자열 사전순 비교다. `determineInitialStatus`는 서버 로컬 TZ(`setHours`)를 쓴다.
- 생성 시 임베딩 Job에는 `jobId` · `attempts`가 없다(부팅 로딩과 다름).
- `dto.totalBudget !== null`은 항상 참이다(DTO 필수 값) → 총예산 0이어도 잠금 + 0원 WITHDRAW 기록.

**정산 cron (`campaign-cron.service.ts`)**
- 매시 정산이 진행 중인 선차감을 지울 수 있다 → [02](02-flow-ad-serving.md) §6.
- `migrateAllSpentFromClickLog`는 캠페인마다 `aggregateClicksByDate(new Date())`를 다시 부른다(루프 안 중복 집계).
- 배치 잠금 해제는 원래 `ACTIVE`였던 캠페인을 무조건 `ACTIVE`로 되돌린다.
- 정산 판단은 `cached.dailySpent !== actualDailySpent`(일일은 완전 일치) · `|totalSpent 차이| > 100`(총액은 허용 오차)으로 기준이 다르다.

**죽은 코드**
- Repository `update()` · `getByTags()` · `resetDailySpent()`는 호출처가 없다. 서비스가 같은 로직을 트랜잭션 안에서 다시 구현했다.
- `// A/B campaign` 주석은 DB 조회를 Redis 조회로 바꾼 지점 표시로 보인다(의도 미확인).
