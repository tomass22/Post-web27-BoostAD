# 20 · Frontend — 광고주 · 퍼블리셔 대시보드

> last-synced: `0cd9062` (2026-12-26)
> 소스: `frontend/**` (React 19 · Vite 7 · TS strict) · 배포: `.github/workflows/front-deploy.yml`
> 실험실의 주 대상은 백엔드다. 이 문서는 **백엔드를 바꿀 때 프론트가 무엇에 기대는지**를 중심으로 적는다.

---

## 1. 스택과 실행

| 항목 | 내용 |
|---|---|
| UI · 빌드 | React 19.2 · Vite 7 · Tailwind 4(`@tailwindcss/vite`) · `vite-plugin-svgr`(`*.svg?react`) |
| 라우팅 | react-router-dom 7 data router (`createBrowserRouter` + loader) |
| 서버 상태 | TanStack Query 5 — **일부만** 쓴다(§5) |
| 클라이언트 상태 | zustand 5 — store 1개 |
| HTTP | `fetch`와 axios가 섞여 있다(§4) |
| 결제 | `@tosspayments/payment-sdk` 1.9 (v1 결제창) |
| 테스트 | 없음 |

- 스크립트: `dev`(vite) · `build`(`tsc -b && vite build`) · `lint`(`eslint .`) · `preview`. 루트 `npm run dev`는 `concurrently`로 sdk · backend · frontend를 함께 띄운다.
- dev 서버는 `NODE_ENV=development`일 때 `../certs/localhost.pem`, `localhost-key.pem`(mkcert)을 읽어 **HTTPS 5173**으로 뜬다. 인증서가 없으면 config 로드에서 죽는다 (`vite.config.ts`).
- alias: `@`=src, `@app` · `@pages` · `@features` · `@shared` (`tsconfig.app.json`과 같음).
- env: `VITE_API_URL`(없으면 `http://localhost:3000`, `4_shared/lib/api/config.ts`) · `VITE_TOSS_CLIENT_KEY`(`ChargeAmountSelector.tsx`).
- 배포: 수동(`workflow_dispatch`) 빌드 → NCP Object Storage에 `s3 sync --delete`. 정적 SPA 호스팅.

## 2. 레이어 (FSD 변형, entities · widgets 없음)

| 레이어 | 경로 | 들어 있는 것 |
|---|---|---|
| app | `src/1_app/` | 라우터(`providers/RouterProvider.tsx`) · QueryProvider(staleTime 1분, gcTime 5분) · ToastProvider · 레이아웃(Dashboard / Onboarding) · 역할 가드 loader(`lib/loader.ts`) |
| pages | `src/2_pages/` | 라우트 화면 14개 슬라이스 |
| features | `src/3_features/` | 13개 슬라이스. 대개 `lib/`(데이터 훅·타입) + `ui/` + `index.ts` |
| shared | `src/4_shared/` | `lib/api`(apiClient · API_CONFIG) · `lib/hooks`(useCurrentUser 등) · 공용 UI |

**의존 방향:** 위 레이어 → 아래 레이어만 import한다. 거꾸로 올라가는 import와 같은 레이어 슬라이스끼리의 import는 0건이다(grep 확인). 단 이를 강제하는 lint 규칙은 없다(`eslint.config.js`는 Vite 기본값).

**지켜지지 않는 부분**
- `index.ts`(public API)를 건너뛴 deep import가 있다: pages → features 5건, app → pages 3건.
- shared에 도메인 로직이 있다: `4_shared/ui/CampaignForm`(캠페인 폼 store · 예산 검증 · 태그 123개 상수), `Header`(로그아웃 API 호출), `useCurrentUser`·`UserProfile`(사실상 user 엔티티).
- 같은 대상을 `@shared/...`와 `@/4_shared/...` 두 표기로 부른다.

## 3. 라우팅과 가드 (`src/1_app/providers/RouterProvider.tsx`, `src/1_app/lib/loader.ts`)

| 경로 | 화면 | 가드 |
|---|---|---|
| `/` | 랜딩 | 없음 |
| `/auth/login`, `/auth/register` | 로그인 · 회원가입 | `guestOnlyLoader` — 로그인 상태면 역할별 홈으로 |
| `/publisher/entry` | (loader만) | `POST /api/users/me/first-login` → 첫 로그인이면 블로그 등록, 아니면 대시보드 |
| `/publisher/onboarding/{blog-admission,sdk-guide}` | 블로그 등록 · SDK 설치 안내 | PUBLISHER |
| `/publisher/dashboard/{main,sdk-guide}` | 수익 대시보드 · SDK 안내 | PUBLISHER + 블로그 있음(`GET /api/blogs/me/exists`) |
| `/advertiser/campaign-create` | 캠페인 생성(3단계) | ADVERTISER |
| `/advertiser/dashboard/{main,campaigns,campaigns/:id,budget,history}` | 대시보드 · 목록 · 상세 · 예산/크레딧 · 실시간 입찰 | ADVERTISER |
| `/payment/{success,fail}` | Toss 결제 복귀 | **없음** |
| `*` | 404 | 없음 |

- 가드는 axios로 `GET /api/users/me`(`withCredentials`)를 부른다. 401이면 `/auth/login`, 역할이 다르면 역할별 홈으로 보낸다.
- `errorElement`가 없다 → 401 외 에러는 react-router 기본 에러 화면.
- lazy 라우트는 SDK 안내 하나뿐이다.

## 4. 백엔드와의 계약

### 인증
- 프론트는 토큰을 만지지 않는다. 백엔드 OAuth 콜백이 HttpOnly 쿠키 `access_token`(`secure`, `sameSite=lax`, **maxAge 15분**)을 심는다 (`backend/src/auth/auth.controller.ts`).
- **refresh가 없다**(프론트 · 백엔드 모두). 15분 뒤 다음 화면 이동에서 loader가 401을 받아 로그인으로 보낸다.
- 회원가입은 쿠키를 심지 않고 `/auth/login?reason=registered`로 보낸다 → 가입 후 한 번 더 로그인해야 한다.

### 응답 형식
- 백엔드 성공 응답: `{status:'success', message, data, timestamp}` (`common/response/success-response`).
- 백엔드에 전역 ExceptionFilter가 없다 → 에러는 Nest 기본 `{statusCode, message, error}`로 온다.
- 프론트의 `status === 'error'` 분기는 사실상 타지 않는다. `!data` 또는 `!response.ok` 분기에서 `message`로 throw돼서 **우연히** 동작한다. 응답 형식을 바꾸는 백엔드 변경은 이 두 분기를 같이 봐야 한다.

### HTTP 호출 방식 세 가지
| 방식 | 위치 | 쓰는 곳 |
|---|---|---|
| `apiClient` (fetch, `credentials:'include'`, **GET 전용**) | `4_shared/lib/api/client.ts` | 조회 대부분 |
| raw `fetch` + `API_CONFIG.baseURL` | 각 feature `lib/` | 생성 · 수정 · 삭제, 이미지 업로드, 결제 승인 |
| axios 기본 인스턴스 (interceptor 없음) | loader · Header · 블로그 등록 | 가드, 로그아웃, 블로그 등록 |

### 호출하는 엔드포인트 (요약)
| 영역 | 엔드포인트 |
|---|---|
| 인증 | 브라우저 이동 `GET /api/auth/google?intent=login|register&role&termsAgreedAt` · `POST /api/auth/logout` |
| 사용자 | `GET /api/users/me` · `POST /api/users/me/first-login` |
| 블로그 | `GET /api/blogs/me/exists` · `POST /api/blogs` · `GET /api/blogs/me/key` |
| 캠페인 | `GET/POST /api/campaigns` · `GET/PUT/DELETE /api/campaigns/:id`(PUT 하나로 수정 · 예산 · 일시정지/재개) · `GET /api/campaigns/:id/click-history` |
| 이미지 | `POST /api/images` (multipart, 5MB, jpeg/png/webp/gif) |
| 광고주 통계 | `GET /api/advertiser/dashboard/stats` · `GET /api/advertiser/keywords/stats` · `GET /api/advertiser/credit/history` |
| 결제 | `POST /api/payments/confirm {paymentKey, orderId, amount}` |
| 입찰 | `GET /api/advertiser/bids/realtime` · **SSE** `GET /api/advertiser/bids/stream` |
| 퍼블리셔 | `GET /api/publisher/earnings/summary` · `GET /api/publisher/earnings/history` |

## 5. 상태 관리

| 종류 | 내용 |
|---|---|
| React Query | 키 3개뿐: `['currentUser']`(잔액도 여기서 파생) · `['blog','me','key']` · `['campaigns','list']`. `useMutation`은 안 쓴다. 로그아웃 시 `queryClient.clear()` |
| zustand | `useCampaignFormStore` (`4_shared/ui/CampaignForm/lib/campaignFormStore.ts`) — **생성 페이지와 수정 모달이 같은 전역 싱글턴을 쓴다** |
| Context | 토스트 1개, 2초 후 닫힘 |
| 로컬 state | 나머지 데이터 훅 10여 개는 `useState`+`useEffect`로 직접 fetch (캐시 · 중복 제거 · abort 없음) |

## 6. 주요 흐름

- **캠페인 생성:** 3단계 폼(Step1 소재·태그 최대 3개·HighIntent / Step2 maxCpc·일예산 최소 3,000원·총예산 ≤ 잔액·기간, 100원 단위 / Step3 확인) → `POST /api/campaigns`. 날짜는 `YYYY-MM-DDT00:00:00+09:00`, 태그는 이름 배열.
- **캠페인 수정:** 같은 폼을 edit 모드로 연다. Step1 → Step3로 바로 가고 예산 단계를 건너뛴다. 총예산은 "추가 금액"만 입력(백엔드가 감액을 거부).
- **크레딧 충전:** Toss 결제창(`requestPayment('카드', {orderId: ORDER_<uuid>})`) → `/payment/success` → `POST /api/payments/confirm`(`useRef`로 중복 호출 방지).
- **실시간 입찰:** 첫 페이지 · 캠페인 필터 없음일 때만 `EventSource`(withCredentials)를 연다. 새 이벤트를 목록 앞에 붙인다.
- **퍼블리셔 SDK 안내:** `blogKey`를 받아 `<script data-blog-key>` 스니펫(auto / manual `data-auto="false"` + `<div data-boostad-zone>`)을 보여 준다 → [30-sdk.md](30-sdk.md).

## 7. 숨겨진 트랩

**백엔드 실험과 엮이는 것**
- **SSE는 끊기면 다시 붙지 않는다.** `onerror`에서 `eventSource.close()`를 불러 브라우저 자동 재연결을 꺼 버린다. 백엔드 SSE에는 heartbeat가 없고(`bid-log.service.ts` `subscribeToBidEvents`), nginx `/api/`는 `proxy_read_timeout 60s`에 `proxy_buffering off`가 없다. 60초 동안 입찰이 없으면 끊길 수 있다. L3(SSE · WebSocket) 실험의 출발점이다.
- **nginx에 `/socket.io/` location이 있지만** 프론트 · 백엔드 어디에도 socket.io가 없다(팀 시절 흔적).
- **SDK 스니펫 URL이 하드코딩돼 있다.** prod에서도 `boostad-sdk-dev` 버킷 주소를 쓴다(`SdkCodeSnippet.tsx:20`). CI가 주입하는 `VITE_SDK_URL`은 코드에서 읽지 않는다.
- **태그 123개 목록이 두 군데**에 있다: `frontend/src/4_shared/ui/CampaignForm/lib/constants.ts`, `backend/src/common/constants.ts`. 지금은 같지만 수동으로 맞춰야 한다.
- `/api/users/me`를 loader(axios)와 `useCurrentUser`(React Query)가 따로 불러 화면 진입마다 최소 2번 호출된다. 부하테스트 시나리오를 짤 때 참고.

**프론트 자체 버그 (코드상 확인)**
- 캠페인 수정에 성공한 뒤 "캠페인 생성"을 누르면 전역 store가 `mode='edit'`에 이전 데이터를 들고 열린다 → Step2를 건너뛰고 POST가 나갈 수 있다. 생성 페이지가 mount 때 reset하지 않는다.
- 수정 모달의 `useEffect` deps가 부모의 inline 객체 리터럴이라 부모가 리렌더될 때마다 Step1과 원본 데이터로 돌아간다 → 제출 실패 시 입력이 사라진다.
- 날짜 검증의 "오늘"이 `toISOString()`(UTC) 기준이라 KST 00~09시에는 하루 전으로 계산된다. 생성은 KST ISO, 수정은 날짜만 보낸다.
- 백엔드 로그아웃 `clearCookie`는 `secure: NODE_ENV==='production'`인데 쿠키를 심을 때는 `secure: true`다 — 속성이 달라 로컬에서 안 지워질 수 있다(백엔드 쪽).

**죽은 코드**
- `3_features/campaignDetail/lib/useSpendingLog.ts`(mock 생성기), `2_pages/publisherSettings`(라우트 없음), `RouterProvider.tsx` 하단 옛 `<Routes>` 주석 약 50줄, 빈 라우트 `/advertiser/onboarding`, 폴더명 오타 `2_pages/campaginCreate`.
