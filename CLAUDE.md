# CLAUDE.md — Post-web27-BoostAD

## 1. 이 레포는

부스트캠프 web27 팀 프로젝트 **BoostAD**(개발 블로그 맥락 기반 RTB 광고 플랫폼)를 포크한 **개인 백엔드 실험실**이다. 기능을 늘리는 게 아니라, 가설을 세우고 **측정으로 검증**하는 게 목적이다. 대상은 대용량 처리 · 정합성 · 쿼리 튜닝 · 데이터 모델링 · 분산 처리 · 스케일링 · 고가용성 · 회복탄력성 · 실시간 통신 · 관측성이다.

| 단계 | 주제 |
|---|---|
| L0 | 관측 기반(Prometheus · Grafana 재구축), 부하테스트 하니스(k6), 실험 환경 |
| L1 | 단일 노드: 데이터 모델링, 쿼리 튜닝, 캐시, 정합성 |
| L2 | 회복탄력성: 서킷 브레이커, 폴백, 타임아웃 |
| L3 | 실시간: SSE, WebSocket |
| L4 | AWS 모방(LocalStack): 비동기 처리, 메시지 큐, 스토리지 |
| L5 | k3s: 스케일 아웃, 고가용성, 분산 처리 |

실험 환경은 미니 PC 한 대(4코어 · 16GB)다. 호스트가 k3s server · 관측 스택 · LocalStack을 맡고, VM 2대가 agent 노드("EC2" 역할)를 맡는다. 원래 팀의 NCP 운영 서버는 없다.

## 2. 작업 전에

- **`docs/codemap/00-INDEX.md`부터 읽는다.** 구조 · 흐름 · 설계 계약 · 함정이 영역별로 정리돼 있다. 세션 시작 훅이 codemap이 HEAD보다 몇 커밋 뒤처졌는지, 어느 영역이 바뀌었는지 알려 준다. 뒤처진 영역은 codemap보다 코드를 믿는다.
- 돈 흐름(경매 · 선차감 · 클릭 · 환원 · 정산)을 건드리면 `docs/codemap/02-flow-ad-serving.md`를 먼저 읽는다.
- 측정 · 벤치마크 전에는 INDEX §4 함정 Top 10을 확인한다(10초 앱 캐시, `/api/benchmark/spent`의 원복 등).
- 반복 작업은 프로젝트 스킬을 쓴다: `boostad-workflow`(이슈 · PR · 머지 후 정리 · 핸드오프) · `boostad-experiment`(측정 · 리포트 · ADR · wiki 반영) · `boostad-codemap`(codemap 갱신 · 검사).

## 3. 문서는 어디에

| 무엇 | 어디 | 비고 |
|---|---|---|
| 왜 · 결정 · 실험 결과 (PRD · ADR · 실험 리포트) | [wiki](https://github.com/tomass22/Post-web27-BoostAD/wiki) — 로컬 `../Post-web27-BoostAD.wiki` | 별도 git 저장소. 수정 후 그 저장소에서 따로 commit · push |
| 지금 코드의 구조 · 계약 · 함정 | `docs/codemap/` | 구조가 바뀐 PR에서 같이 고친다 (INDEX §3 매핑표 · §5 갱신 규칙) |
| 작업 단위 | GitHub 이슈 · PR | 로컬에 sprint · issue · pr 문서를 만들지 않는다 |
| 개인 메모 | `docs_personal/` · `issue/` · `pr/` | gitignore. 공개 저장소 · wiki로 옮기지 않는다 |

- 실험이 끝나면 wiki [실험 이력 인덱스](https://github.com/tomass22/Post-web27-BoostAD/wiki/%EC%8B%A4%ED%97%98-%EC%9D%B4%EB%A0%A5-%EC%9D%B8%EB%8D%B1%EC%8A%A4)에 이슈 · PR · 문서를 묶어 사례를 추가한다(포트폴리오 · 이력서 근거).
- 설계 계약을 바꾸는 결정은 wiki ADR을 쓰고 `docs/codemap/90-history.md`에 링크한다.

## 4. 실험 원칙

- **실험 1개 = 문서 1개.** 가설 → 기준선 → 방법 → 결과 → 결론 → What-if 확장 → 한계 · 용인.
- 모든 수치에 **측정 환경 등급(E1~E3)** 을 붙인다. 정의는 wiki 「미니 PC 실험 환경 구성 가이드」 §4.
- 전후 비교는 **같은 벤치 · 같은 조건 안에서만** 한다. 서로 다른 측정의 숫자를 이어 붙이지 않는다.
- 측정 전용 코드는 프로덕션 경로와 분리하고(`backend/src/benchmark/`), 바꾼 상태는 원복한다.
- 부하테스트 도구는 **k6**로 통일한다(#17). 기존 autocannon 스크립트는 옮길 때까지만 둔다.

## 5. 작업 흐름

- **TASK 이슈 → 하위 이슈 → 하위 이슈 1개 = PR 1개.** 구현 전에 이슈를 먼저 만든다. 양식은 `.github/ISSUE_TEMPLATE/`(TASK · FEAT · BUG).
- 브랜치: `feature/…` · `fix/…` · `refactor/…` · `perf/…` · `docs/…` · `chore/…` + 이슈 번호(예: `docs/claude-md-14`).
- 커밋: `type: 요약 (#이슈)`. type은 feat · fix · refactor · perf · chore · docs. 제목은 한국어 한 줄, 본문은 bullet.
- PR: `.github/PULL_REQUEST_TEMPLATE/`(FEATURE · BUG · REFACTOR · PERF · DOCS) 중 하나. 제목은 `[Feat] …` 형식.
  - 배경 → 레이어별 변경 범위 → 흐름(mermaid) → **결정(선택지 → 근거 → 선택)** → 보류 · 후속 → 체크리스트 → 영향. 짧고 명료하게.
- 리뷰는 내장 `/code-review`를 쓴다. 기준은 아래 §7이다.
- **머지는 사용자가 승인한 PR만** 한다.

## 6. 하드 규칙

- **PR base는 `origin/develop`** (`tomass22/Post-web27-BoostAD`). 원본 팀 저장소(boostcampwm2025)로는 PR을 올리지 않는다. `upstream` remote는 없다.
- 설치된 `gh`는 2.4.0이다. `gh label` · sub-issue 명령이 없고 `gh pr checks`가 불안정하다 → `gh api`로 처리한다.
- **wiki 링크는 절대 URL**(`https://github.com/tomass22/Post-web27-BoostAD/wiki/…`)로 쓴다. `[[ ]]`는 올리면 동작하지 않는다.
- wiki 문서 단계 접두어는 **`L1‐`처럼 U+2010(‐)** 을 쓴다. 일반 하이픈(`-`)은 화면에서 공백으로 바뀐다.
- `.env*`는 읽지도 커밋하지도 않는다. 토큰 · 비밀번호는 `.env` · k8s Secret에만 둔다.
- 로컬 `mysql/init/*.sql`(gitignore)에는 실제 사용자 것으로 보이는 이메일 · Google sub가 있다. **레포 · wiki · 실험 리포트 · PR · 이슈에 옮기지 않는다.** 시드가 필요하면 가짜 데이터로 새로 만든다.
- 공유할 Claude 설정은 `.claude/settings.json`에 둔다. `settings.local.json`은 전역 gitignore로 빠져 있다.

## 7. 리뷰 기준 — 현재 설계 계약

아래는 **지금의 설계 계약**이다. 더 나은 구조로 바꿀 수 있다. 다만 깨는 변경은 버그가 아니라 **설계 변경**이므로 ADR과 실험 근거를 같이 남겨야 한다. 근거 없이 깨는 diff는 리뷰에서 지적한다. 자세한 근거는 각 codemap 문서의 "현재 설계 계약" 절에 있다.

**예산 · 과금** (codemap 02 · 10 · 14)
1. 비딩 경로의 진실은 Redis다. 경매 · 예산 검증은 Redis만 보고, MySQL은 클릭 로그 기준 정산으로 따라온다.
2. 예산은 낙찰 전에 **Lua로 원자 선차감**한다. 검증과 증가는 한 스크립트 안에 있어야 한다. spent 변경은 Lua(또는 `JSON.NUMINCRBY`)로만 한다.
3. 선차감은 클릭(확정) · 이탈 · TTL 만료(환원) 중 **정확히 하나**로 끝난다. "처리 완료" 표시는 rollback · 백업 키 삭제다. 환원이 끝난 노출의 클릭은 과금하지 않는다.
4. 패배자는 반드시 환원한다.
5. 과금 단가는 우승자 maxCpc(1가격)다. 정산의 단일 진실은 `ClickLog ⋈ ViewLog.cost`다.
6. 노출 · 클릭은 멱등이다. view는 `postUrl + visitorId + isHighIntent`, click은 `viewId` 기준으로 15분에 한 번만 처리한다(Redis만 보장).

**캐시 · 인덱스** (codemap 10 · 12)

7. 캠페인 캐시(`campaign:{id}`) 쓰기는 **저장소 메서드로만** 한다. 캐시를 바꾸는 모든 경로는 매칭 인덱스 `rtb:match-index`도 같이 바꾼다.
8. 매칭 인덱스 키는 `campaign:*` 네임스페이스 밖에 둔다.
9. 본문 전체를 읽고 다시 쓰는 경로(`saveCampaignCacheById`)는 정산 cron처럼 배치 잠금 안에서만 쓴다.
10. 후보 자격 규칙(ACTIVE · 날짜 · deletedAt · hasEmbedding · isHighIntent)은 매처 한 곳에만 둔다.

**캠페인 · 잔액** (codemap 11)

11. 광고주 잔액 변경은 `User` 비관적 잠금 → balance 갱신 → `CreditHistory(balanceAfter)` 기록을 **한 트랜잭션**에서 한다.
12. 캠페인 수정 · 삭제는 **Redis PAUSE → DB 변경 → Redis 동기화** 순서다. 수정 경로는 spent를 뺀 필드만 동기화한다.
13. 총예산은 감액할 수 없다.

**그 밖에 리뷰에서 보는 것**
- 구조(모듈 · 파일 · 흐름 · 키 · 테이블)를 바꿨는데 codemap을 안 고쳤으면 지적한다(INDEX §3 매핑표 기준).
- 이미 알려진 함정(INDEX §4, 각 문서의 "숨겨진 트랩")을 새 코드가 반복하거나 넓히면 지적한다.
- 새 `@Public` 엔드포인트, 클라이언트 값을 그대로 믿는 과금 · 로그 경로는 반드시 근거를 묻는다.

## 8. 명령어

```bash
# 로컬 인프라 (nginx · redis · mysql) — 앱은 호스트에서
docker compose -f docker-compose.local.yml up -d --build
npm run dev                                         # 루트: SDK watch · backend watch · vite
cd backend && npm run build && npm run start:worker # Worker는 dev에 없다. 안 띄우면 임베딩 0 → 후보 0

# 검사
cd backend && npx tsc --noEmit -p tsconfig.json
cd frontend && npx tsc -b
cd backend && npm test
npm run format:check
```

- 응답을 마칠 때 **Stop 훅**(`.claude/hooks/stop-typecheck.sh`)이 develop 이후 바뀐 패키지만 위 타입 검사를 돌리고, 실패할 때만 block한다. 같은 변경 상태의 실패는 한 번만 막는다 — 못 고치면 이유를 사용자에게 알린다.
- `backend/.env`의 `DB_PORT`는 13306이다(코드 기본값 3306과 다르다). 로컬 실행 세부는 `docs/codemap/40-infra.md` §2.
- 루트 `npm run lint`는 backend에서 `--fix`로 파일을 고친다. 검사만 하려면 패키지별로 `npx eslint`를 쓴다.
