---
name: boostad-codemap
description: BoostAD의 docs/codemap을 갱신하거나 검사할 때 쓴다 — 구조(모듈 · 파일 · 흐름 · Redis 키 · 테이블 · 설계 계약)를 바꾼 작업을 PR로 올리기 전, 세션 시작 훅이 "codemap N커밋 뒤처짐"을 알렸을 때, "codemap 갱신해", "코드맵 맞춰" 같은 요청에 해당한다.
---

# boostad-codemap

codemap은 **지금 코드의 구조 · 흐름 · 설계 계약 · 함정** 지도다. 갱신 규칙의 정본은 `docs/codemap/00-INDEX.md` §5, 소스 → 문서 매핑은 §3이다.

## 1. 고칠지 판단

고친다: 모듈 · 파일 추가 · 삭제, 흐름 · 순서 변경, Redis 키 · TTL · Lua 반환값, 테이블 · 컬럼 · 인덱스, 설계 계약 변경, 새로 찾은 함정 또는 고쳐서 사라진 함정.
안 고친다: 함수 · 변수 이름 변경, 내부 구현 정리, 테스트만 추가.

## 2. 절차

1. 기준점과 바뀐 파일:
   ```bash
   h=$(grep -m1 -oE 'last-synced:[[:space:]]*`?[0-9a-f]{7,40}' docs/codemap/00-INDEX.md | grep -oE '[0-9a-f]{7,40}$')
   git diff --name-only "$h"..HEAD -- . ':(exclude)docs/codemap' ':(exclude)CLAUDE.md' ':(exclude).claude'
   ```
   PR 작업 중이면 작업 트리 변경(`git status --short`)도 포함한다.
2. INDEX §3 매핑표로 고칠 문서를 고른다. 표에 없는 경로가 나오면 표에 행을 추가한다.
3. **코드를 직접 읽고** 해당 절을 고친다. 문서 구조(책임 · 파일 · 흐름 · 현재 설계 계약 · 숨겨진 트랩)를 유지하고, 근거는 `파일:줄` 또는 함수명으로 단다. 추측은 쓰지 않는다 — 확인 못 한 건 "확인 필요"로 적는다.
4. 설계 계약이 바뀌었으면: 해당 문서의 "현재 설계 계약" 절 + `CLAUDE.md` §7 요약 + wiki ADR 링크를 `90-history.md`에. ADR 없이 계약을 바꾸는 코드는 PR에서 지적 대상이다.
5. 함정을 새로 찾았거나 고쳤으면 해당 문서 트랩 절과, 돈 흐름 · 측정을 틀리게 만드는 것이면 INDEX §4 Top 10도 고친다.
6. **`last-synced` 올리기** — 커밋 순서가 중요하다:
   - 코드 변경을 먼저 커밋한다.
   - 고친 문서 각각과 INDEX의 `last-synced`를 **그 코드 커밋의 해시**(`git rev-parse --short HEAD`)와 날짜로 바꾼다.
   - codemap만 따로 커밋한다(`docs: codemap 갱신 — <영역> (#이슈)`). 세션 시작 훅은 codemap · `CLAUDE.md` · `.claude/`만 바꾼 커밋을 뒤처짐으로 세지 않으므로 머지 뒤 "최신"이 된다.
   - PR은 merge commit으로 머지한다. squash하면 해시가 develop 이력에서 사라진다.
7. 검사:
   ```bash
   python3 .claude/skills/boostad-codemap/scripts/check_codemap.py
   CLAUDE_PROJECT_DIR=$PWD bash .claude/hooks/session-start.sh   # 갱신 커밋 뒤 "최신"이어야 한다
   ```

## 3. 쓰는 원칙

- 파일 목록 나열이 아니라 **흐름 · 계약 · 함정** 위주. 코드를 열면 바로 보이는 것은 적지 않는다.
- 문서 하나가 300줄을 넘으면 쪼개고 INDEX 목록 · 매핑표를 고친다.
- 공개 저장소다. 시드 SQL의 개인정보, `.env` 값, 실제 blogKey · 캠페인 UUID는 적지 않는다.
- wiki 링크는 절대 URL(`boostad-experiment`의 `wiki_link.py`).
