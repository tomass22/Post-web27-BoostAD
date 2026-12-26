# 30 · SDK — 블로그에 심는 광고 스크립트

> last-synced: `0cd9062` (2026-12-26)
> 소스: `sdk/**` (TypeScript, Vite lib 모드 IIFE) · 배포: `.github/workflows/sdk-deploy.yml`
> 서버 쪽 처리: [02-flow-ad-serving.md](02-flow-ad-serving.md) · [14-be-log-bidlog-metrics.md](14-be-log-bidlog-metrics.md) §2

---

## 1. 책임

외부 블로그에 `<script>` 한 줄로 들어가서 **글의 태그 추출 → 경매 요청 → 배너 렌더 → 노출 · 클릭 · 이탈 보고**를 한다.
자동 모드에서는 독자의 읽기 행동 점수가 70점을 넘으면 광고를 "고의도(high intent)" 광고로 바꿔 한 번 더 경매한다.

## 2. 파일

| 파일 | 역할 |
|---|---|
| `src/index.ts` | IIFE 진입점. 의존성을 `BoostAdSDK`에 주입하고 DOMContentLoaded(또는 즉시)에 `init()` |
| `src/shared/config/sdk-config.ts` | `document.currentScript.dataset`에서 `data-blog-key` · `data-auto` · `data-context` 읽기 |
| `src/shared/config/constants.ts` | `API_BASE_URL = ${VITE_API_URL \|\| 'http://localhost:3000'}/api`(빌드 시점 고정), 태그 사전 `TAGS` 115개 |
| `src/shared/types/index.ts` | 요청 · 응답 타입, 전략 인터페이스(TagExtractor · APIClient · AdRenderer · BehaviorTracker) |
| `src/features/BoostAdSDK.ts` | 오케스트레이터: 자동/수동 분기, 글 페이지 판별, 삽입 위치, MutationObserver |
| `src/features/TagExtractor.ts` | h1/h2 텍스트와 태그 링크(`a[rel=tag]`, `a[href*="/tag/"]`, `.box-tag` 등)를 소문자로 → `TAGS` 이름과 **부분 문자열 매칭** |
| `src/features/DecisionAPIClient.ts` | `POST /api/sdk/decision` (수동 모드면 tags 대신 `[context]`) |
| `src/features/BehaviorTracker.ts` | 스크롤 · 체류 · 복사 · 외부 링크 클릭으로 점수. 70점 도달 **5초 뒤** 콜백 |
| `src/features/BannerAdRenderer.ts` | 레이아웃 4종(모바일 / ≤120px / ≤200px / Full), `escapeHtml`, 인라인 스타일, 클릭 핸들러 |
| `src/features/AdTracker.ts` | view · click · dismiss 전송, 페이지 이탈 리스너 |
| `test/test-blog{,2,3}.html` | 수동 확인용 페이지 (자동 테스트 없음) |

## 3. 심는 방법

```html
<!-- 자동 모드 -->
<script src="{SDK_URL}/sdk/sdk.js" data-blog-key="KEY" async></script>

<!-- 수동 모드: data-auto="false"와 data-context가 둘 다 있어야 한다 -->
<script src="{SDK_URL}/sdk/sdk.js" data-blog-key="KEY" data-auto="false" data-context="협업도구" async></script>
<div data-boostad-zone></div>  <!-- 앞의 2개까지만 -->
```

스니펫은 퍼블리셔 대시보드가 만들어 준다(`frontend/src/3_features/sdkInstallation/ui/SdkCodeSnippet.tsx`).

## 4. 자동 모드 흐름

1. **글 페이지 판별** `isPostPage()`: `window.tistory.type === 'post'` → tistory 도메인이면 `/^\/\d+$/` 또는 `/entry/` → 그 외 사이트는 `/admin`, `/manage`, `/login`, `/signup`만 빼고 모두 글로 본다.
2. **1차 광고:** 본문 첫 `p, h2` 앞에 `#boostad-first-ad` → `decision(score=0, isHighIntent=false)`를 await → 렌더 → `campaign-view` → 그다음 행동 추적 시작.
3. **점수 70 이상 + 5초:** 1차 광고 DOM 제거 → 뷰포트 하단에 가장 가까운 `<p>` 뒤에 `#boostad-second-ad` → `decision(score, isHighIntent=true)`. 렌더 중 `tracker.reset()`이 1차 view의 dismiss를 보낸다.
4. **클릭:** `campaign-click`(keepalive, 응답 안 기다림) → `window.open(url, '_blank')`.
5. **이탈:** `beforeunload` · `visibilitychange(hidden)` · `pagehide(persisted 아님)`에서 클릭 안 했으면 `campaign-dismiss`(keepalive). `visible` · `pageshow`(bfcache 복원)에서 다시 보낼 수 있게 리셋.

**행동 점수:** 스크롤 50% +20, 80% +30(최대 깊이 기준) · 체류 `min(40, floor(분 × 30))` · 일반 복사 +5/회 · 코드 블록 복사 +15/회 · `target=_blank` 링크 클릭 +10/회. 복사 · 클릭 없이 70점이 되려면 스크롤 80% + 체류 80초 이상.

**수동 모드:** `[data-boostad-zone]` 앞 2개에만 렌더(중복은 Set으로 방지), body를 MutationObserver로 감시(100ms 디바운스, SPA 대응). 행동 추적은 없다 → 항상 score 0 · isHighIntent false.

## 5. 서버 호출

| 시점 | 요청 | payload | credentials |
|---|---|---|---|
| 1차 · 2차 결정 | `POST /api/sdk/decision` | blogKey, tags(이름 배열), postUrl(`location.href`), behaviorScore, isHighIntent | include (응답으로 `visitor_id` 쿠키) |
| 렌더 직후 | `POST /api/sdk/campaign-view` | blogKey, auctionId, campaignId, postUrl, isHighIntent, behaviorScore, `positionRatio: null` | include (`visitor_id` 없으면 400) |
| 클릭 | `POST /api/sdk/campaign-click` | viewId, blogKey, postUrl | include · keepalive |
| 이탈 | `POST /api/sdk/campaign-dismiss` | viewId, blogKey, postUrl | **없음** · keepalive · 204 |

- `sendBeacon`이 아니라 **`fetch keepalive`**다(코드 주석: AdBlock 우회).
- 결정 실패 시 `{status:'error', campaign:null}`을 만들고 컨테이너를 지운다. view 실패 시 viewId가 null로 남는다.

## 6. 빌드 · 배포

- `vite build`: lib 모드, IIFE, 전역 이름 `DevAd`(옛 프로젝트명), 산출물 `dist/sdk.js` 하나(terser). production에서는 `drop_console`로 warn · error까지 지운다.
- `npm run dev` = `vite build --watch --mode development`(console 유지).
- 플러그인 `copy-to-backend`가 빌드마다 `backend/public/sdk.js`로 복사한다. Nest `useStaticAssets`가 `http://localhost:3000/sdk.js`로, 로컬 nginx가 `https://localhost/sdk/sdk.js`로 내보낸다.
- prod: `sdk-deploy.yml`이 `s3://$NCP_SDK_BUCKET/sdk/`에 sync(`--delete`, `public-read`, `max-age=300`). prod 백엔드 이미지와 prod nginx는 SDK를 서빙하지 않는다.
- 패키지명 `@devad/sdk` 0.1.0. CI(`pr-ci.yml`)에 SDK job이 없다.

## 7. 현재 설계 계약 (불변 조건)

1. **SDK는 서버를 신뢰 경계 밖에서 부른다.** 인증은 blogKey + `postUrl` 도메인뿐이고, 서버는 SDK가 보낸 값(점수 · 의도 · campaignId)을 검증 없이 받는다 → 서버 쪽에서 막아야 할 것은 서버에서 막는다.
2. **노출 1건 = view 1번 → click 또는 dismiss 중 하나.** 클릭하면 dismiss를 보내지 않는다(`hasClicked`).
3. **렌더는 `escapeHtml`을 거친 문자열만** 넣는다.

## 8. 숨겨진 트랩

**서버 실험과 엮이는 것**
- **`visitor_id`는 SameSite=None 3자 쿠키다.** 3자 쿠키를 막는 브라우저에서는 view가 400 → viewId 없음 → 클릭이 안 된다(추론, 실측 미확인). 부하테스트 스크립트는 decision 응답의 `Set-Cookie`를 다음 요청에 실어야 한다.
- `VITE_API_URL` 없이 빌드하면 배포본이 `http://localhost:3000/api`를 부른다.
- CORS: 요청이 `credentials: include`라 `CORS_ORIGIN`이 프론트 도메인만이면 외부 블로그 origin이 막힌다. `CORS_ORIGIN`이 비었거나 `*`일 때만 origin을 그대로 반사해 통과한다(`backend/src/main.ts`).
- 버전 없는 경로에 덮어쓰고 `max-age=300` → 롤백 불가, 배포 후 5분간 신 · 구 버전 섞임.
- 태그 사전이 115개라 백엔드 상수(123개)의 116–123을 글에서 뽑지 못한다.

**SDK 자체**
- **AdTracker가 렌더러당 하나다.** 수동 모드 zone 2개면 2번째 렌더의 `reset()`이 1번째 view에 dismiss를 보내고, 1번째 광고를 클릭하면 2번째의 viewId · URL이 쓰인다. `trackView`를 await하지 않아 viewId가 덮이는 경쟁도 있다.
- `trackClick`은 viewId가 null이면 `window.open` 전에 return한다. `preventDefault`는 이미 됐으므로 view 기록이 실패하면 **광고를 눌러도 아무 일도 안 일어난다.**
- 탭을 오갈 때마다 dismiss가 다시 나갈 수 있다(서버는 두 번째부터 no-op).
- `touchend`에 이동 임계값이 없어 광고 위에서 시작한 스크롤도 클릭으로 처리될 수 있다.
- 문서 전체 click 리스너가 광고 자체 클릭에도 +10점을 준다.
- 태그 부분 문자열 오탐: `go` ⊂ "algorithm", `ai` ⊂ "main", `java` ⊂ "javascript", `sql` ⊂ "mysql".
- 자동 모드는 SPA 라우팅 때 다시 초기화되지 않는다. 전역 `DevAd`에는 export가 없어 외부 API가 없다.
- `renderEmptyState`("광고 없음")에는 도달할 수 없다. 추적 interval은 멈추지 않는다(`stop()` 호출처 없음).
- `test-blog2.html`은 옛 이름 `data-devad-zone`을 쓰고 `data-auto`가 없어 실제로는 자동 모드로 돈다. 테스트 페이지는 등록된 블로그 도메인과 같은 호스트에서 열어야 한다(`file://`면 가드가 400/403).
