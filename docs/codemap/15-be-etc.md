# 15 · BE — 블로그 · 결제 · 이미지 · 태그 · 공통

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/blog/**` · `backend/src/common/**` · `backend/src/payment/**` · `backend/src/image/**` · `backend/src/tag/**` · `backend/src/config/**` · `backend/src/types/**`
> 전역 설정(`main.ts` · `app.module.ts`)은 [01-overview.md](01-overview.md) §3

---

## 1. blog — 블로그 등록 · blogKey · SDK 요청 검증

| 파일 | 역할 |
|---|---|
| `blog.controller.ts` · `blog.service.ts` | 등록(`POST /api/blogs`, PUBLISHER만) · `GET /api/blogs/me/exists` · `GET /api/blogs/me/key` |
| `entities/blog.entity.ts` | `Blog` — `domain` unique, `blog_key` unique, `verified`(미사용), soft delete |
| `repository/redis-blog.cache.repository.ts` | `blog:{id}`(RedisJSON 7일) · `blog:key:{blogKey}` → id(7일) · `blog:exists:set`(TTL 없음) |
| `common/guards/blog-key-validation.guard.ts` | **SDK · RTB 요청 검증** (`/api/sdk/*` 전부) |

**등록:** 역할 확인 → `domain = new URL(blogUrl).hostname` → DB 중복이면 409 → 저장 → Redis 캐시 + blogKey 인덱스.
**부팅:** `ml.model.ready` 이벤트 때 전체 블로그를 Redis에 올린다(캠페인과 같은 방식).

**`BlogKeyValidationGuard`**
1. body의 `blogKey` · `postUrl` 필수 → `postUrl`의 hostname 추출.
2. Redis `blog:key:{blogKey}` → `blog:{id}`. 없으면 DB `findByBlogKey`. 둘 다 없으면 403.
3. hostname을 소문자 · 끝 점 제거 · `www.` 제거로 정규화해 `blog.domain`과 비교. 다르면 403.
4. `req.blog`, `req.visitorId`(쿠키 `visitor_id`) 설정.

- 검증은 **body의 `postUrl`만** 본다. `Origin` 헤더는 보지 않는다 → blogKey만 알면 어디서든 그 블로그 명의로 요청할 수 있다(blogKey는 페이지 소스에 공개돼 있다).

## 2. payment — Toss 결제 승인

| Method | Path | 인증 |
|---|---|---|
| POST | `/api/payments/confirm {paymentKey, orderId, amount}` | JWT |
| POST | `/api/payments/webhook` | 주석은 "인증 없이"지만 `@Public`이 없어 **전역 JWT가 걸린다** |

**승인 흐름 (`payment.service.ts`):** `1,000 ≤ amount ≤ 10,000,000` → `POST https://api.tosspayments.com/v1/payments/confirm`(Basic `TOSS_SECRET_KEY:`) → 실패면 400 → `totalAmount !== amount`면 400 → `status === 'DONE'`이면 `AdvertiserService.chargeCredit`. 결제 · 주문 테이블은 없다.

## 3. image — 캠페인 이미지 업로드

- `POST /api/images` (multipart `file`, JWT) → MIME 화이트리스트(jpeg/png/webp/gif) · 5MB 확인 → NCP Object Storage(S3 호환, aws-sdk v2)에 `campaigns/user-{userId}/{timestamp}-{uuid}{ext}`로 `public-read` 업로드 → URL 반환.
- `deleteImage` · `listImages`는 자정 cron의 고아 이미지 정리(prod만)에서만 쓴다.

## 4. tag

- `entities/tag.entity.ts` — `Tag(id, name unique)`, Campaign과 M:N(`CampaignTag`). API는 없다.
- **태그 이름의 원천은 `common/constants.ts` `AVAILABLE_TAGS`(id 1–123)**다. 프론트(`frontend/src/4_shared/ui/CampaignForm/lib/constants.ts`)와 SDK(`sdk/src/shared/config/constants.ts`, 1–115)에도 사본이 있다.

## 5. common · config · types

| 경로 | 내용 |
|---|---|
| `common/constants.ts` | `AVAILABLE_TAGS` |
| `common/response/success-response.ts` | `{status:'success', message, data, timestamp}` 생성 함수. 컨트롤러가 직접 부른다(인터셉터 아님) |
| `common/guards/blog-key-validation.guard.ts` | §1 |
| `config/typeorm.config.ts` | mysql, entities glob, `autoLoadEntities:false`, **`synchronize = NODE_ENV !== 'production'`**, `timezone:'+09:00'` |
| `types/authenticated-request.ts` · `types/express.d.ts` | `req.user` 타입 (두 파일 내용 중복) |
| `types/campaign.ts` · `types/click-log.ts` · `types/dto/*` | **미사용** (import 0건) |

## 6. 현재 설계 계약 (불변 조건)

1. **SDK 요청은 blogKey + 도메인 일치로만 인증한다.** JWT를 쓰지 않는다(외부 블로그에서 오는 요청).
2. **도메인은 DB unique + 앱 사전 검사로 이중 보호**한다. 블로그는 PUBLISHER만 만든다.
3. **결제 금액은 Toss 응답의 `totalAmount`와 일치해야** 충전한다.
4. **태그는 `AVAILABLE_TAGS`에 있는 이름만** 받는다.

## 7. 숨겨진 트랩

**blog**
- **가드가 DB fallback 결과를 캐시에 다시 쓰지 않는다.** 7일 TTL이 지나면 재부팅 전까지 **모든 SDK · RTB 요청이 DB를 친다** — 부하 실험에서 눈여겨볼 지점.
- 등록 시 도메인을 정규화하지 않는다(가드만 정규화) → `www.a.com`과 `a.com`을 둘 다 등록할 수 있다.
- 사용자당 블로그 1개 제약이 없다. `findByUserId`는 임의의 첫 행을 돌려준다.
- DB 저장 후 Redis 저장이 실패하면 500인데 DB 행은 남아 재시도하면 409. 동시 등록 경쟁의 unique 위반도 409가 아니라 500.
- `blog:exists:set`은 쓰기만 하고 읽는 곳이 없다.

**payment**
- 웹훅은 Toss 서버가 쿠키 없이 부르므로 401이 난다. 처리 로직도 TODO(로그만).
- body가 DTO 클래스가 아니라 인라인 타입이라 `ValidationPipe`가 검증하지 않는다. `amount`가 문자열로 오면 Toss 승인(돈 캡처)이 끝난 뒤 `!==` 비교에서 실패한다 → **돈은 빠지고 크레딧은 안 들어가며 취소 · 보상이 없다.** `chargeCredit` 실패도 마찬가지.
- orderId · paymentKey를 저장하지 않아 우리 쪽 멱등이 없다(Toss의 중복 승인 거부에 기댄다).
- Toss 호출에 타임아웃이 없다. `TOSS_SECRET_KEY`가 없으면 부팅 때 에러 로그만 남기고 계속 뜬다.
- 결제를 거치지 않는 충전 API가 따로 있다 → [13](13-be-auth-user-advertiser-publisher.md) §7.

**image**
- MIME은 클라이언트가 보낸 값이고 확장자도 `originalname`을 그대로 쓴다.
- multer `limits`가 없어 파일 전체를 메모리에 올린 뒤에야 크기를 본다. nginx `client_max_body_size`는 기본 1MB라 1~5MB 업로드는 nginx에서 413이 난다 → [40](40-infra.md) §6.
- 캠페인 `image` 필드는 아무 URL이나 받는다(업로드한 이미지로 제한하지 않음).

**tag**
- **시드 `mysql/init/01_Tag.sql`은 1–115, 상수는 1–123**이다. 116–123(게임 · 학습도구 · 실시간 협업 등)은 검증을 통과하지만 저장 때 조용히 빠진다 → [11](11-be-campaign.md) §6.
- SDK의 태그 사전은 115개라 116–123을 글에서 뽑지도 못한다.

**config**
- `synchronize`가 `NODE_ENV`에 묶여 있다. prod compose는 `${NODE_ENV:-development}`로 덮어쓰므로 secret이 비면 **운영 DB에서 스키마 자동 동기화가 켜진다** → [40](40-infra.md) §6.
