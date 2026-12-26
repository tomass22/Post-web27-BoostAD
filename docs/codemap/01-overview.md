# 01 · 개요 — 무엇이고 어떻게 생겼나

> last-synced: `0cd9062` (2026-12-26)
> 소스: 저장소 루트 · `backend/src/main.ts` · `backend/src/app.module.ts` · `backend/src/worker.main.ts`

---

## 1. 무엇인가

**BoostAD** — 개발 블로그용 **맥락 기반 광고 플랫폼**. 글의 기술 태그와 독자의 읽기 행동을 보고, 실시간 경매(RTB)로 어울리는 광고를 고른다.

| 역할 | 하는 일 | 쓰는 화면 · 코드 |
|---|---|---|
| 광고주 (ADVERTISER) | 크레딧 충전 → 캠페인(소재 · 태그 · CPC · 예산 · 기간) 생성 → 성과 · 실시간 입찰 확인 | `frontend` 광고주 대시보드 |
| 퍼블리셔 (PUBLISHER) | 블로그 등록 → `blogKey`로 SDK 설치 → 클릭 수익(CPC의 80%) | `frontend` 퍼블리셔 대시보드 + `sdk` |
| 독자 | 글을 읽는다. SDK가 노출 · 클릭 · 이탈을 보고한다 | `sdk` |

과금은 **클릭당(CPC)**이고, 경매 시점에 예산을 Redis에서 먼저 잡아 두는 **선차감** 구조다 → [02](02-flow-ad-serving.md).

**이 저장소의 위치:** 부스트캠프 web27 팀 프로젝트(2025.12 – 2026.02)를 포크한 **개인 백엔드 실험실**이다. 기능 추가보다 정합성 · 성능 · 확장 · 관측 실험이 목적이다(로드맵 L0 ~ L5 → [90](90-history.md)).

## 2. 저장소 구조

| 경로 | 내용 | 문서 |
|---|---|---|
| `backend/` | NestJS 11 · TypeORM(MySQL 8) · ioredis(+RedisJSON, Lua) · BullMQ · `@xenova/transformers` | 10 ~ 19 |
| `frontend/` | React 19 · Vite 7 · react-router 7 · TanStack Query · zustand · FSD 변형 | [20](20-frontend.md) |
| `sdk/` | 블로그 삽입용 IIFE 스크립트 (Vite lib 모드) | [30](30-sdk.md) |
| `nginx/` · `redis/` · `docker-compose.*.yml` · `monitoring/` · `certs/` | 로컬 · 운영 인프라, Prometheus · Grafana | [40](40-infra.md) |
| `mysql/init/` | 로컬 initdb SQL (**git 미추적**, `sql.txt`만 있음) | [19](19-data-model.md) |
| `.github/` | 이슈 · PR 양식, workflow 5개 | [40](40-infra.md) §5 |
| `.claude/` | Claude Code 훅 (SessionStart: codemap drift 알림) | — |
| `docs/codemap/` | 이 문서들 | [00](00-INDEX.md) |
| `docs_personal/` · `issue/` · `pr/` | 개인 메모 (**gitignore**) | — |

루트 `package.json`(`web27-boostcamp`)은 workspaces가 아니다. 패키지마다 `npm install`을 따로 한다.

## 3. 백엔드 전역 설정

| 항목 | 내용 | 위치 |
|---|---|---|
| 전역 prefix | `/api` (정적 `public/`은 prefix 없이 루트 — `sdk.js`) | `main.ts` |
| 검증 | `ValidationPipe({whitelist, forbidNonWhitelisted, transform})` | `main.ts` |
| 쿠키 | `cookie-parser` | `main.ts` |
| CORS | `CORS_ORIGIN`이 없거나 `*`면 **요청 origin을 그대로 반사 + credentials**, 아니면 콤마 목록 | `main.ts` |
| 전역 가드 | `APP_GUARD = JwtCookieGuard` — `@Public()` 없으면 JWT 쿠키 필수 | `app.module.ts` |
| 전역 인터셉터 | `HttpMetricsInterceptor` (Prometheus) | `metrics/metrics.module.ts` |
| 예외 필터 | **없음** → 에러는 Nest 기본 `{statusCode, message, error}` | — |
| 성공 응답 | 컨트롤러가 `successResponse()`로 직접 감싼다 `{status, message, data, timestamp}` | `common/response/` |
| 스케줄 · 이벤트 | `ScheduleModule`(cron) · `EventEmitterModule` | `app.module.ts` |
| rate limit | `ThrottlerModule` 주석 처리 → **없음** | `app.module.ts` |
| DB | `config/typeorm.config.ts` (`synchronize = NODE_ENV !== 'production'`, `timezone +09:00`) | [19](19-data-model.md) |

## 4. 백엔드 모듈 지도

```mermaid
flowchart LR
  subgraph API["API 프로세스 (main.ts → AppModule)"]
    RTB[rtb] --> CAMP[campaign]
    RTB --> BIDLOG[bid-log]
    RTB --> BLOG[blog]
    RTB --> CACHE[cache]
    SDK[sdk] --> LOG[log]
    SDK --> CACHE
    SDK --> CAMP
    SDK --> USER[user]
    CAMP --> LOG
    CAMP --> IMG[image]
    CAMP --> USER
    CAMP --> Q[queue]
    ADV[advertiser] --> CAMP
    ADV --> LOG
    PAY[payment] --> ADV
    AUTH[auth] --> USER
    AUTH --> CACHE
    PUB[publisher] --> USER
    BENCH[benchmark] --> CAMP
    METRICS[metrics]
  end
  subgraph WORKER["Worker 프로세스 (worker.main.ts → WorkerModule)"]
    EW[EmbeddingWorker]
    TTL[RedisTTLWorker]
  end
  Q -. embedding-queue .-> EW
  CACHE -. "rollback:view 만료 이벤트" .-> TTL
```

- 모든 모듈이 `@Global` `RedisModule`(ioredis 클라이언트 하나)을 공유한다.
- 저장소는 **추상 클래스 + 구현 주입**(예: `CampaignRepository` → `TypeOrmCampaignRepository`, `CampaignCacheRepository` → `RedisCampaignCacheRepository`)이다. 구현을 바꾸는 실험은 모듈의 `providers`만 바꾸면 된다.
- campaign → advertiser 의존은 순환을 피하려고 끊겨 있다(`forwardRef` 주석). 그래서 `CampaignService`가 `CreditHistory`를 트랜잭션 manager로 직접 쓴다.

## 5. 규모 (2026-12-26)

| 영역 | 파일 | 줄 |
|---|---:|---:|
| backend/src | 약 130 | 약 11,500 (campaign 3,041 · benchmark 1,525 · rtb 1,164 · auth 699 …) |
| frontend/src | 209 (+ 에셋) | 10,774 |
| sdk/src | 10 | 1,722 |

테스트는 사실상 없다(백엔드 "should be defined" 수준, 프론트 · SDK 없음).

## 6. 이 codemap 읽는 법

- **각 문서 = 책임 · 파일 · 흐름 · 현재 설계 계약(불변 조건) · 숨겨진 트랩.** 함수 목록은 적지 않는다 — 코드를 보면 된다.
- **"현재 설계 계약"**은 지금 코드가 지키는 약속이다. 더 나은 구조로 바꿀 수 있지만, 바꾸려면 ADR(wiki)과 실험 근거를 남긴다.
- **"숨겨진 트랩"**은 코드만 훑어서는 안 보이는 함정이다. "(미확인)"은 코드상 추론이고 실측 · 재현을 안 했다는 뜻이다.
- 각 문서 머리의 `last-synced` 이후 해당 경로가 바뀌었으면 **코드를 믿는다.** 세션 시작 훅이 얼마나 뒤처졌는지 알려 준다.
