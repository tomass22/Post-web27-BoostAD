# 19 · 데이터 모델 — MySQL · Redis

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/**/entities/*.entity.ts` (스키마의 정본) · `mysql/init/*.sql` (**로컬 전용, git 미추적**) · Redis 키는 각 `*.cache.repository.ts`
> 모듈별 사용처: [11](11-be-campaign.md) · [12](12-be-cache-redis-queue-worker.md) · [14](14-be-log-bidlog-metrics.md)

---

## 1. 스키마는 어디서 오나

| 출처 | 상태 |
|---|---|
| TypeORM 엔티티 10개 | 저장소에 있다. **사실상 스키마의 정본** |
| `mysql/init/00_generate_tables.sql` ~ `09_ViewLog.sql` | `.gitignore`(`mysql/init/*.sql`)라 **커밋된 적이 없다.** 저장소에는 `sql.txt` 자리표시만 있다. 로컬 MySQL 볼륨을 처음 만들 때만 실행된다 |
| 마이그레이션 | 없다 |
| `synchronize` | `NODE_ENV !== 'production'`이면 켜진다 (`config/typeorm.config.ts`) |

→ **새로 clone하면 init SQL이 없다.** 개발 모드에서는 synchronize가 엔티티로 테이블을 만든다(태그 · 시드 데이터는 비어 있음). 미니 PC 실험 환경을 만들 때 시드 생성 스크립트가 따로 필요하다.
→ init SQL의 인덱스 · FK 이름(`IDX_…`, `FK_…`)이 TypeORM 생성 이름이라, synchronize로 만든 DB를 덤프한 것으로 보인다.

## 2. ERD

```mermaid
erDiagram
  User ||--o{ Campaign : "user_id FK"
  User ||--o{ Blog : "user_id FK"
  User ||--o{ OAuthAccount : "user_id FK"
  User ||--o| UserCredential : "user_id PK=FK"
  User ||--o{ CreditHistory : "user_id"
  Campaign |o--o{ CreditHistory : "campaign_id"
  Campaign ||--o{ CampaignTag : "FK CASCADE"
  Tag ||--o{ CampaignTag : "FK"
  Campaign ||..o{ BidLog : "논리 참조"
  Blog ||..o{ BidLog : "논리 참조"
  Campaign ||..o{ ViewLog : "논리 참조"
  Blog ||..o{ ViewLog : "논리 참조"
  BidLog }o..o| ViewLog : "auction_id 논리"
  ViewLog ||--o{ ClickLog : "view_id FK"
```

## 3. 테이블

| 테이블 | 엔티티 | PK | 주요 컬럼 | 제약 · 인덱스 |
|---|---|---|---|---|
| `User` | `user/entities/user.entity.ts` | int AI | email, role(PUBLISHER/ADVERTISER/ADMIN), **balance**, first_login_at, terms_agreed_at, deleted_at | UNIQUE(email) |
| `Campaign` | `campaign/entities/campaign.entity.ts` | varchar UUID | user_id, title, content, image, url, max_cpc, daily_budget, total_budget(NULL), daily_spent, total_spent, last_reset_date, status(PENDING/ACTIVE/PAUSED/ENDED), start_date, end_date, is_high_intent, deleted_at | FK user_id. status · 날짜 인덱스 없음 |
| `CampaignTag` | (campaign 엔티티의 M:N) | (campaign_id, tag_id) | — | FK 둘 (campaign 쪽만 CASCADE) |
| `Tag` | `tag/entities/tag.entity.ts` | int AI | name | UNIQUE(name) |
| `Blog` | `blog/entities/blog.entity.ts` | int AI | user_id, domain, name, blog_key, verified | UNIQUE(blog_key), UNIQUE(domain), FK user_id |
| `OAuthAccount` | `auth/entities/oauth-account.entity.ts` | int | provider(GOOGLE), provider_subject, email, email_verified | UNIQUE(provider, provider_subject), UNIQUE(user_id, provider) |
| `UserCredential` | `auth/entities/user-credential.entity.ts` | user_id | password_hash | 미사용 |
| `CreditHistory` | `advertiser/entities/credit-history.entity.ts` | int | user_id, type(CHARGE/WITHDRAW), amount, balance_after, campaign_id(NULL), description | init SQL에 **없음** |
| `BidLog` | `bid-log/entities/bid-log.entity.ts` | int AI | auction_id, campaign_id, blog_id, status(WIN/LOSS), bid_price, reason, is_high_intent, behavior_score, post_url(500), created_at | **PK 외 인덱스 · FK 없음** |
| `ViewLog` | `log/entities/view-log.entity.ts` | int AI | auction_id, campaign_id, blog_id, post_url(255), cost, position_ratio, is_high_intent, behavior_score, created_at | **PK 외 인덱스 · FK 없음** |
| `ClickLog` | `log/entities/click-log.entity.ts` | int AI | view_id, created_at | FK view_id → ViewLog. UNIQUE 없음 |

### 엔티티 ↔ init SQL 불일치
1. `CreditHistory` 테이블이 init SQL에 없다 → synchronize가 꺼진 DB에서는 크레딧 기능이 런타임 오류.
2. `User.terms_agreed_at`이 엔티티에만 있다.
3. `CampaignTag.tag_id` FK: SQL은 CASCADE 없음, TypeORM junction 기본값은 CASCADE → synchronize 때 FK가 바뀔 수 있다(미확인).
4. 주석과 실제가 다름: `ViewLog.cost` "2nd price" ↔ 실제 1가격, `BidLog` "TTL 적용" ↔ 구현 없음.

## 4. Redis 키

| 키 | 타입 | TTL | 쓰는 곳 → 읽는 곳 | 문서 |
|---|---|---|---|---|
| `campaign:{uuid}` | RedisJSON | 24h (전체 저장 때만 갱신) | 캠페인 서비스 · cron · Lua · Worker → 매처 · cron · Worker | [10](10-be-rtb.md) · [12](12-be-cache-redis-queue-worker.md) |
| `rtb:match-index` | Hash (field = 캠페인 id) | 없음 | 캠페인 캐시 저장소(증분 · 재구축) → 매처 | [10](10-be-rtb.md) §5 |
| `auction:{auctionId}` | String JSON `{blogId, cost}` | 15m | RTB → view 기록 | [02](02-flow-ad-serving.md) |
| `dedup:view:{high\|normal}:post:{sha256(postUrl)}:visitor:{visitorId}` | String `LOCK` → viewId | 15m | view 멱등 | [12](12-be-cache-redis-queue-worker.md) §3 |
| `dedup:click:view:{viewId}` | String `1` | 15m | click 멱등 | 〃 |
| `rollback:view:{viewId}` | String JSON `{campaignId, cost, createdAt}` | 15m | view → click · dismiss · 만료 이벤트 | 〃 |
| `backup:rollback:view:{viewId}` | String JSON | 30m | view → Worker · click | 〃 |
| `blog:{id}` | RedisJSON | 7d | 블로그 서비스 → 가드 | [15](15-be-etc.md) §1 |
| `blog:key:{blogKey}` | String (blogId) | 7d | 블로그 서비스 → 가드 | 〃 |
| `blog:exists:set` | Set | 없음 | 블로그 서비스 → (읽는 곳 없음) | 〃 |
| `oauth:state:{uuid}` | String JSON | 15m | 로그인 시작 → 콜백(사용 후 DEL) | [13](13-be-auth-user-advertiser-publisher.md) §2 |
| `bull:embedding-queue:*` | BullMQ 내부 | Job 옵션 | 캠페인 서비스 → Worker | [12](12-be-cache-redis-queue-worker.md) §5 |
| 채널 `__keyevent@0__:expired` | Pub/Sub | — | Redis → TTL Worker | 〃 |

- Redis 밖의 캐시: `getAllCampaigns()` 결과를 프로세스 메모리에 10초(API · Worker 각자), 태그 임베딩을 매처 메모리 Map에(만료 없음).
- `SCAN`을 쓰는 곳은 `campaign:*` 하나뿐이다. 그래서 이 접두어 아래에는 RedisJSON 본문만 둔다.

## 5. 현재 설계 계약 (불변 조건)

1. **엔티티가 스키마의 정본이다.** init SQL은 로컬 편의용이다. 스키마를 바꾸면 엔티티를 고친다(마이그레이션 도입은 L1 후보).
2. **로그 테이블(BidLog · ViewLog · ClickLog)은 append-only + 논리 참조**다. 쓰기 경로에 FK 검사를 두지 않는다.
3. **당일 spent의 실시간 원장은 Redis `campaign:{id}`**, 확정 원장은 `ClickLog ⋈ ViewLog.cost`, MySQL `Campaign.daily_spent/total_spent`는 정산 결과의 사본이다.
4. **`campaign:*` 접두어에는 RedisJSON 본문만 둔다.**

## 6. 숨겨진 트랩

- **로그 테이블에 인덱스가 없다** — `auction_id`, `campaign_id`, `created_at` 조회가 전부 풀스캔. 경매 응답 경로(`findByAuctionId`)와 대시보드 · 정산 집계가 여기에 걸린다. 인덱스 · 파티셔닝 · 보관 정책 실험의 1순위다.
- `Campaign` PK가 UUID 문자열(varchar 255)이다. 로그 테이블의 `campaign_id`도 문자열이라 인덱스를 만들면 크기가 커진다.
- `User.balance` 한 컬럼이 광고주 예산 잔액과 퍼블리셔 누적 수익을 겸한다.
- **로컬 init SQL의 `02_User.sql` · `05_OAuthAccount.sql`에는 실제 사용자 것으로 보이는 이메일 · Google sub가 들어 있다.** 커밋된 적은 없다(gitignore). 공개 저장소 · wiki · 실험 리포트에 옮기지 말 것.
- Redis는 로컬에서 `allkeys-lru`라 TTL 없는 키(`rtb:match-index`, `blog:exists:set`)와 BullMQ 키도 축출 대상이다 → [02](02-flow-ad-serving.md) §6.
