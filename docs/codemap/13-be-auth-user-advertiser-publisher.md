# 13 · BE — 인증 · 사용자 · 광고주 · 퍼블리셔

> last-synced: `0cd9062` (2026-12-26)
> 소스: `backend/src/auth/**` · `backend/src/user/**` · `backend/src/advertiser/**` · `backend/src/publisher/**`
> 결제(크레딧 충전 진입점)는 [15-be-etc.md](15-be-etc.md) §2

---

## 1. 인증 모델 한눈에

| 항목 | 내용 |
|---|---|
| 로그인 수단 | Google OIDC만. `UserCredential`(password_hash) 엔티티는 있지만 로컬 로그인은 없다 |
| 토큰 | 쿠키 `access_token` = HS256 JWT(`sub=userId`, `role`, `email`), **만료 15분**. refresh 없음 |
| 전역 가드 | `APP_GUARD = JwtCookieGuard` (`auth/guards/jwt-cookie.guard.ts`). `@Public()`(`auth/decorators/public.decorator.ts`)이 없으면 모든 라우트가 JWT 필요 |
| 역할 | `ADVERTISER` · `PUBLISHER` · `ADMIN`(enum만). **`@Roles` 같은 역할 가드는 없다** — 서비스마다 DB `verifyRole`로 따로 확인한다 |
| SDK 요청 | JWT 대신 `BlogKeyValidationGuard`(blogKey + 도메인) → [15](15-be-etc.md) §1 |

## 2. auth

| 파일 | 역할 |
|---|---|
| `auth.controller.ts` | `GET /api/auth/google` · `GET /api/auth/google/callback` · `POST /api/auth/logout` (모두 Public) |
| `auth.service.ts` (`OAuthService`) | state 발급 · 검증, code → 토큰 교환, id_token 검증(jose, Google JWKS), 가입/로그인 판정, JWT 서명 |
| `entities/oauth-account.entity.ts` | `OAuthAccount` — unique (provider, provider_subject), (user_id, provider) |

**흐름**
1. `GET /api/auth/google?intent=login|register&role&termsAgreedAt` → state UUID를 Redis `oauth:state:{uuid}`(TTL 900초)에 저장 → Google로 302.
2. 콜백: state GET → 만료 확인 → DEL(1회용) → `oauth2.googleapis.com/token` 교환 → id_token iss · aud 검증.
3. 판정:
   - 미가입 + login → `/auth/register?reason=not_found`
   - 미가입 + register → `email_verified` 필수, 같은 이메일이면 409 → User · OAuthAccount 생성 → `/auth/login?reason=registered` (**쿠키 안 줌**)
   - 가입됨 + register → `?reason=already_exists`
   - 가입됨 + login → `handleFirstLogin`(웰컴 크레딧) → JWT 쿠키(`httpOnly`, `sameSite=lax`, `secure`, 15분) → PUBLISHER는 `/publisher/entry`, 그 외 `/advertiser/dashboard/main`
4. 가드: 쿠키 JWT 검증 → `req.user = {userId, role, email}`. 실패면 401.

## 3. user

| 파일 | 역할 |
|---|---|
| `user.controller.ts` | `GET /api/users/me`(JWT 내용 + DB balance) · `POST /api/users/me/first-login` → `{isFirstLogin}` |
| `user.service.ts` | `handleFirstLogin` |
| `entities/user.entity.ts` | `User` — email unique, role 기본 PUBLISHER, `balance` int, `first_login_at`, `terms_agreed_at`, soft delete |
| `repository/typeorm-user.repository.ts` | `verifyRole` · `incrementBalance` · `setFirstLoginAtIfNull` 등. 다른 모듈이 `UserRepository`를 주입받아 쓴다 |

**첫 로그인:** `UPDATE ... SET first_login_at=NOW WHERE id=? AND first_login_at IS NULL`의 affected 수로 판정한다(원자적 · 멱등). ADVERTISER면 별도 트랜잭션에서 잠금 후 100,000원을 더하고 `CHARGE`를 기록한다. OAuth 콜백과 `first-login` API가 둘 다 불러도 한 번만 지급된다.

## 4. advertiser

| Method | Path | 비고 |
|---|---|---|
| GET | `/api/advertiser/dashboard/stats` | ADVERTISER 확인. 클릭 · 노출 · CTR과 "KST 오늘 0시까지" 대비 증감 |
| POST | `/api/advertiser/credit/charge` `{amount ≥ 1000}` | ⚠️ **결제 없이 충전**, 역할 검사 없음 |
| GET | `/api/advertiser/credit/history?limit&offset` | `CreditHistory` + 캠페인 이름 join |
| GET | `/api/advertiser/keywords/stats?limit(≤100)&offset&sortBy&order` | 태그별 노출 · 클릭 · CTR. 메모리 정렬 · 페이지네이션 |

- `advertiser.service.ts` `chargeCredit`: 트랜잭션 → `User` 잠금 → balance 증가 → `CreditHistory(CHARGE, balanceAfter)`. Payment 모듈도 이 메서드를 쓴다.
- `entities/credit-history.entity.ts`: `CreditHistory` (`CHARGE` / `WITHDRAW`, `balance_after`, `campaign_id`).
- CTR은 캠페인별 CTR의 **단순 평균**이다(가중 평균 아님).
- `bid-log`의 광고주 입찰 API(`/api/advertiser/bids/*`)는 [14-be-log-bidlog-metrics.md](14-be-log-bidlog-metrics.md).

## 5. publisher

| Method | Path | 내용 |
|---|---|---|
| GET | `/api/publisher/earnings/summary` | 누적 = `User.balance` 그대로, 오늘 = ClickLog → ViewLog → Blog join `SUM(FLOOR(cost*0.8))` (서버 로컬 자정 이후) |
| GET | `/api/publisher/earnings/history?offset&limit(≤100)` | 클릭 수익 내역 (ClickLog → ViewLog → Campaign · Blog join) |

- 실제 적립은 SDK 클릭 시점(`backend/src/sdk/sdk.service.ts` `recordClick`)에 `incrementBalance(floor(cost × 0.8))`로 일어난다. **원장(CreditHistory)이 없다.**
- `scripts/migrate-past-earnings-simple.ts`(`npm run migrate:earnings`): 모든 PUBLISHER의 balance를 **0으로 만든 뒤** ClickLog로 재계산하는 독립 스크립트.
- 역할 검사가 없다.

## 6. 현재 설계 계약 (불변 조건)

1. **광고주 잔액 변경 = 잠금 + balance + `CreditHistory(balanceAfter)` 한 트랜잭션.** 예외: 퍼블리셔 수익(`incrementBalance`, 원장 없음)과 마이그레이션 스크립트.
2. **OAuth state는 1회용이고 만료를 확인한다.**
3. **register 의도로는 로그인 토큰을 주지 않는다.** 가입과 로그인을 분리한다.
4. **웰컴 크레딧은 조건부 UPDATE로 한 번만.**
5. **수익 배분율 0.8은 네 곳에 하드코딩**돼 있어 같이 바꿔야 한다: `backend/src/publisher/publisher.service.ts`(2곳) · `backend/src/sdk/sdk.service.ts` · `backend/src/publisher/scripts/migrate-past-earnings-simple.ts`.

## 7. 숨겨진 트랩

**보안 · 돈**
- **`POST /api/advertiser/credit/charge`는 결제 없이 크레딧을 무제한 충전한다** (`advertiser.controller.ts:21`). Toss 승인 경로(`/api/payments/confirm`)를 우회한다.
- `incrementBalance`가 `balance + ${amount}`를 SQL에 문자열로 넣는다(`typeorm-user.repository.ts:80`). 지금 호출자는 숫자만 넘기지만 위험한 패턴이다.
- **`User.balance` 한 컬럼을 두 용도로 쓴다.** 광고주에겐 예산 잔액, 퍼블리셔에겐 누적 수익. ADVERTISER가 퍼블리셔 요약 API를 부르면 예산 잔액이 "총수익"으로 나온다.

**정합성**
- 가입 시 User 생성과 OAuthAccount 생성이 **같은 트랜잭션이 아니다**(`auth.service.ts:277-288`). 두 번째가 실패하면 고아 User가 남아 이후 가입은 409, 로그인은 "미가입"으로 갇힌다.
- 웰컴 크레딧: 1단계 UPDATE와 2단계 지급 트랜잭션이 분리돼 있어 2단계 실패 시 영구 누락.
- OAuth state의 GET과 DEL이 원자적이지 않다(GETDEL 아님). Redis TTL(15분)과 값 안의 `expiresAt`(10분)도 다르다.

**동작**
- refresh · 토큰 폐기 수단이 없다. JWT의 role은 최대 15분 낡을 수 있다.
- 로그인 쿠키는 `secure: true` 고정, 로그아웃 `clearCookie`는 `secure: NODE_ENV==='production'` — 속성이 달라 개발 환경에서 안 지워질 수 있다.
- 콜백에서 예외가 나면 프론트로 리다이렉트하지 않고 JSON 에러를 그대로 보여 준다.
- `termsAgreedAt` 쿼리 값을 검증 없이 `new Date()`로 바꾼다.
- ADMIN은 enum에만 있고 로그인하면 광고주 화면으로 간다.

**성능 (L1 실험 후보)**
- **광고주 대시보드가 요청마다 ViewLog · ClickLog를 통째로 읽는다** (`log/repository/typeorm-log.repository.ts` `listViewLogs` · `listClickLogs`의 조건 없는 `find()`). 클릭마다 `getViewLog`를 다시 부르는 N+1이 있고, 증감 계산을 위해 이걸 두 번 한다. 로그가 쌓일수록 선형으로 느려진다.
- 키워드 통계는 태그가 여러 개인 캠페인의 노출 · 클릭을 태그마다 중복 합산한다(의도 미확인).
- `GetCreditHistoryDto`에 `@IsOptional`이 없고 기본 `limit=1000`이라 컨트롤러의 `|| 20`이 안 탄다. 상한도 없다.
- 시간대가 섞여 있다: advertiser는 명시적 KST 오프셋, publisher · campaign은 서버 로컬 TZ, TypeORM은 `+09:00`.
