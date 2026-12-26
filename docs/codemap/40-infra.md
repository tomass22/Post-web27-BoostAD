# 40 · 인프라 — 로컬 실행 · 운영 구성 · 모니터링 · CI/CD

> last-synced: `0cd9062` (2026-12-26)
> 소스: `docker-compose.local.yml` · `docker-compose.prod.yml` · `nginx/**` · `redis/**` · `backend/Dockerfile.prod` · `monitoring/**` · `.github/workflows/**` · 루트 `package.json`
> 미니 PC 실험 환경(L0 · L4 · L5) 설계는 wiki [미니 PC 실험 환경 구성 가이드](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EB%AF%B8%EB%8B%88-PC-%EC%8B%A4%ED%97%98-%ED%99%98%EA%B2%BD-%EA%B5%AC%EC%84%B1-%EA%B0%80%EC%9D%B4%EB%93%9C)

---

## 1. 한눈에

| 구분 | 로컬 | 팀 시절 운영 (NCP) |
|---|---|---|
| nginx | compose (80 · 443, mkcert TLS) | 컨테이너 :80, TLS는 Cloudflare에서 종료 |
| API | 호스트에서 `nest start --watch` :3000 | 컨테이너 `node dist/main.js` |
| Worker | 호스트에서 수동 실행 | 컨테이너 `node dist/worker.main.js` |
| MySQL | compose `mysql:8.0` **13306**→3306 | 외부 호스트 (`DB_HOST`) |
| Redis | compose `redis/redis-stack-server:latest` **16379**→6379 | 외부 호스트 (`REDIS_HOST`) — **RedisJSON 필수** |
| 프론트 | 호스트 `vite` :5173 (HTTPS) | NCP Object Storage 정적 호스팅 |
| SDK | 백엔드 정적 파일 `/sdk.js` | NCP Object Storage `/sdk/sdk.js` |
| 모니터링 | 없음 | 별도 서버의 Prometheus + Grafana |

## 2. 로컬 실행 순서

1. `mkcert localhost 127.0.0.1 ::1` → 결과를 `certs/localhost.pem`, `certs/localhost-key.pem`으로 바꾼다(안내 `certs/*.pem.txt`). nginx 이미지 빌드와 Vite HTTPS 둘 다 필요하다.
2. `docker compose -f docker-compose.local.yml up -d --build` — nginx · redis · mysql만 뜬다(앱은 호스트에서).
3. `backend/.env`를 맞춘다. **`DB_PORT=13306`**(코드 기본값은 3306). Redis 기본값 16379는 compose와 맞는다.
4. 루트에서 `npm run dev` — `concurrently`로 SDK watch 빌드(→ `backend/public/sdk.js`) · `nest start --watch` · `vite`.
5. **Worker는 루트 dev에 없다.** `cd backend && npm run build && npm run start:worker`. 안 띄우면 임베딩이 안 만들어져 매칭 후보가 0개다.
6. `https://localhost`로 접속. SDK는 `https://localhost/sdk/sdk.js`.

- 로컬 MySQL은 `./mysql/init`을 initdb로 마운트한다. 이 SQL은 git에 없다 → [19](19-data-model.md) §1.
- 루트 스크립트: `dev` · `build`(frontend · backend, SDK 제외) · `build:sdk` · `lint`(backend는 `--fix`) · `format` · `format:check`.
- backend 스크립트: `start:dev` · `start:prod` · `start:worker` · `test` · `test:e2e` · `migrate:earnings` · `load-test`(autocannon).

## 3. nginx 라우팅

| location | 로컬 (`nginx.local.conf`) | 운영 (`nginx.prod.conf`, `server_name api.boostad.site`) |
|---|---|---|
| `/healthz` | 200 | 200 |
| `/api/` | `host.docker.internal:3000` | `backend:3000` (Upgrade 헤더, 60s, 버퍼링 기본 on) |
| `/api` | 308 → `/api/` | 308 → `/api/` |
| `/sdk/sdk.js` | backend `/sdk.js` | — |
| `/socket.io/` | backend (3600s, buffering off) | 같음 — **백엔드에 socket.io가 없어 죽은 설정** |
| `/` | `host.docker.internal:5173` (Vite HMR) | **444** |
| `:8080 /stub_status` | — | 사설 대역만 (nginx-exporter용) |

- 운영은 Cloudflare IP 대역을 `set_real_ip_from` + `real_ip_header CF-Connecting-IP`로 받고 `X-Forwarded-Proto https`를 고정한다.
- rate limit(`limit_req`) · gzip · `client_max_body_size` 설정이 없다.

## 4. 운영 compose와 모니터링

**`docker-compose.prod.yml`:** nginx(80) · backend(expose 3000) · backend-worker(같은 이미지, `NODE_ENV` · `REDIS_*`만) · node-exporter(host network 9100) · nginx-exporter(**9113 공개**). MySQL · Redis는 compose 밖이다.
**`backend/Dockerfile.prod`:** node:24-slim 3단계(deps · build · runner), `ENV NODE_ENV=production`, `USER node`. `public/`은 복사하지 않는다. `backend/Dockerfile.local`은 쓰이지 않는 stub.

**모니터링 (`monitoring/`, 별도 서버):** Prometheus v2.52(`127.0.0.1:9090`) + Grafana 10.4(`127.0.0.1:3000`), 15초 scrape.

| job | 대상 |
|---|---|
| backend-app | nginx 경유 `:80/api/metrics` |
| node-exporter | 서버 3대 (사설 IP 하드코딩) |
| nginx-exporter | `:9113` |

- 대시보드 1개 `monitoring/grafana/dashboards/boostad-backend-overview.json`: 상태 · HTTP(RPS · p95 · 5xx · inflight · Top10 route) · SSE 연결 · nginx · 서버 리소스.
- **없는 것:** Worker 메트릭, Redis · MySQL exporter, 알림 규칙 · Alertmanager. L0 "관측 처음부터 다시" 과제의 출발점이다.

## 5. CI/CD (`.github/workflows/`)

| workflow | 트리거 | 하는 일 |
|---|---|---|
| `pr-ci.yml` | `pull_request` | backend(install · lint · test · build), frontend(install · lint · build), docker-build(`compose -f prod build`) |
| `back-deploy.yml` | 수동 | NCR에 backend · nginx 이미지 push → SSH로 서버에서 `compose pull && up -d` |
| `front-deploy.yml` | 수동 | 빌드 → NCP 버킷 `s3 sync --delete` |
| `sdk-deploy.yml` | 수동 | 빌드 → `s3://$NCP_SDK_BUCKET/sdk/` |
| `monitoring-deploy.yml` | 수동 | bastion 경유 SSH → monitoring compose |

- push 자동 배포는 주석 처리돼 있다(팀 종료 후 비활성화).
- **이 포크의 상태:** Actions 권한은 켜져 있지만 **실행 이력 0건**, secrets · variables 0개다. PR #9 · #19 · #20에도 `pr-ci`가 돌지 않았다(원인 미확인 — 포크는 Actions 탭에서 한 번 활성화해야 할 수 있다). 배포 workflow는 secrets가 없어 돌려도 실패한다.

## 6. 현재 설계 계약 (불변 조건)

1. **API와 Worker는 같은 코드 · 같은 이미지, 다른 진입점**이다. Worker는 Redis만 필요하다.
2. **Redis는 RedisJSON 모듈이 있어야 한다** (`JSON.GET/SET/NUMINCRBY`, Lua 안에서도). 일반 Redis 이미지로 바꾸면 비딩이 멈춘다.
3. **비밀 값은 env로만** 넣는다. `.env*`는 커밋하지 않는다(변수 이름은 각 문서와 workflow 참조).

## 7. 숨겨진 트랩

- **`NODE_ENV`와 TypeORM `synchronize`:** Dockerfile은 production이지만 prod compose가 `${NODE_ENV:-development}`로 덮어쓴다 → env가 비면 **운영 DB에서 스키마 자동 동기화가 켜진다**(엔티티에 없는 인덱스가 지워질 수 있음).
- **업로드 크기:** nginx 기본 `client_max_body_size 1m` vs 백엔드 이미지 한도 5MB → 1~5MB 업로드는 413.
- **SSE:** `/api/advertiser/bids/stream`이 `/api/` 블록(버퍼링 on, 60s)을 탄다. 백엔드는 heartbeat도 `X-Accel-Buffering: no`도 없다 → [14](14-be-log-bidlog-metrics.md) §8.
- **외부 노출:** `/api/metrics` · `/api/benchmark/*` · `/api/campaigns/manual-reset`이 `@Public`이고 nginx가 `/api/`를 통째로 넘긴다. 9113은 0.0.0.0에 열리고 9100은 host network다.
- **Redis 축출 정책:** 로컬은 `allkeys-lru`(maxmemory 2gb). BullMQ 키 · 환원 정보 · spent 원장이 한 Redis에 있어 축출되면 조용히 깨진다. BullMQ는 `noeviction`을 요구한다. 운영 설정은 미확인. `redis/redis-master.local.conf`는 어디에도 마운트되지 않는 고아 파일이다(compose `REDIS_ARGS`와 내용 중복).
- **env 파일이 둘:** 로컬 compose는 루트 `.env`(없음 → 기본값 `test_user`/`test_db`)를, 백엔드는 `backend/.env`를 읽는다. 따로 맞춘다.
- **포트 겹침:** Grafana 기본 3000이 로컬 API 3000과 겹친다. 로컬 nginx가 80 · 443을 잡는다.
- **ML 모델을 런타임에 받는다:** `Xenova/all-MiniLM-L6-v2`를 컨테이너가 새로 뜰 때마다 Hugging Face에서 내려받는다(외부 접근 필요, 기동 지연). 캐시 경로 권한(`USER node`) 문제 가능성은 미확인.
- **rate limit이 어디에도 없다.** Throttler는 주석, nginx도 없음. `trust proxy`가 없어 `req.ip`가 nginx IP다.
- **pr-ci 구멍:** docker-build job은 prod compose에 `build:`가 없어 사실상 no-op. backend lint는 `--fix`라 고칠 수 있는 문제로는 실패하지 않는다. SDK job이 없다. CI는 Node 20, 이미지는 Node 24.
- **배포 브랜치:** 이미지는 dispatch한 ref로 만들고 서버의 compose 파일은 `DEPLOY_BRANCH`(기본 `feature/deploy`)로 체크아웃한다 → 둘이 어긋날 수 있다.
- **front-deploy 버킷 fallback:** `NCP_FRONT_BUCKET || NCP_BUCKET` + `--delete` → 프론트 버킷 secret이 비면 캠페인 이미지 버킷을 지울 수 있다.
- compose에 healthcheck가 없고 `depends_on`은 순서만 보장한다. redis 이미지 태그가 `latest`다.
- gitignore 패턴 `localhost-key+2.pem`과 mkcert 실제 파일명 `localhost+2-key.pem`이 다르다. 로컬 nginx 이미지에는 개인키가 들어간다.
- README · package.json의 링크가 팀 저장소를 가리킨다. README에 로컬 실행 가이드가 없다.
