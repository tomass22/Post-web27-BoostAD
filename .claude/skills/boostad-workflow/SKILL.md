---
name: boostad-workflow
description: BoostAD 실험실에서 작업 단위를 다룰 때 쓴다 — TASK · 하위 이슈 만들기, 브랜치 · 커밋, PR 본문 작성, 머지 후 정리, 세션을 넘길 때의 핸드오프. "이슈 만들어", "PR 올려", "머지하고 다음", "이어서 하자" 같은 요청에 해당한다.
---

# boostad-workflow

규칙의 정본은 `CLAUDE.md` §5 · §6이다. 이 스킬은 그 규칙을 **실제로 실행하는 순서와 명령**만 담는다. 양식 본문은 `.github/` 정본을 읽어서 쓰고 여기에 복제하지 않는다.

## 1. 작업 시작 — 이슈부터

1. 큰 주제면 **TASK 이슈**(`.github/ISSUE_TEMPLATE/TASK.md`)를 만들고, 하위 작업을 표로 확정한다(하위 이슈 · 범위 · 브랜치 → base · 선행).
2. 하위 작업마다 이슈를 만든다: 기능 FEAT · 버그 BUG · 그 외는 FEAT 양식에 `[CHORE]` · `[DOCS]` · `[PERF]` 제목.
3. 라벨은 종류(`feature` · `bug` · `chore` · `documentation` · `perf` · `refactor` · `task`) + 로드맵 단계(`L0`~`L5`)를 붙인다.
4. **하위 이슈 1개 = PR 1개.** 이슈 범위가 커지면 PR을 키우지 말고 이슈를 쪼갠다.

`gh`가 2.4.0이라 라벨 · sub-issue는 `gh api`로 한다.

```bash
R=tomass22/Post-web27-BoostAD
gh issue create -R $R --title "[FEAT] …" --body-file /path/body.md          # 번호 확인
gh api -X POST repos/$R/issues/<번호>/labels -f 'labels[]=feature' -f 'labels[]=L1'
# sub-issue 연결: sub_issue_id는 이슈 "번호"가 아니라 "id"
id=$(gh api repos/$R/issues/<하위번호> --jq .id)
gh api -X POST repos/$R/issues/<TASK번호>/sub_issues -F sub_issue_id=$id
gh api repos/$R/issues/<TASK번호>/sub_issues --jq '.[].number'               # 확인
```

## 2. 브랜치 · 커밋

- `git switch develop && git pull --ff-only origin develop` 후 `<type>/<짧은-이름>-<이슈번호>`로 딴다.
- 커밋 제목 `type: 요약 (#이슈)`, 본문은 bullet. 이슈를 닫는 커밋 본문에 `closes #N`.
- 코드 커밋과 codemap 갱신 커밋은 나눈다 → `boostad-codemap` 스킬.
- 커밋 메시지 끝의 Co-Authored-By 줄은 시스템이 지정한 형식을 따른다.

## 3. PR

1. 양식 고르기: `.github/PULL_REQUEST_TEMPLATE/` 의 FEATURE · BUG · REFACTOR · PERF · DOCS. **그 파일을 읽고** 섹션을 채운다.
2. 본문 원칙 (Cathori PR 스타일):
   - **배경**은 2~3줄: 무엇이 문제였나.
   - **변경 범위는 레이어별 표**(controller · service · repository · Redis · 인프라 · 문서).
   - **흐름은 mermaid** 하나. 바뀐 경로만 그린다.
   - **결정은 표**: 쟁점 · 선택지 · 선택 · 근거. 버린 안을 반드시 적는다.
   - 보류 · 후속은 이슈 번호로. 체크리스트는 **실제로 돌린 것만** 체크하고 결과를 적는다.
   - 성능 PR은 측정 환경 등급(E1~E3)과 같은 벤치 안의 전후 수치.
3. 생성: `gh pr create -R $R --base develop --head <브랜치> --title "[Feat] …" --body-file …`
4. 머지 전 리뷰가 필요하면 `/code-review`(기준은 `CLAUDE.md` §7).
5. **머지는 사용자가 그 PR을 승인한 뒤에만**: `gh pr merge <번호> -R $R --merge`. squash · rebase 금지 — codemap `last-synced` 해시가 develop 이력에 남아야 한다.

## 4. 머지 후 정리

```bash
gh api repos/$R/pulls/<번호> --jq .merged              # true 확인
git switch develop && git pull --ff-only origin develop && git branch -d <브랜치>
```

- TASK 이슈 본문의 해당 체크박스를 `[x] … (PR #N)`으로 고친다: 본문을 `gh api …/issues/<TASK> --jq .body`로 받아 고치고 `gh api -X PATCH …/issues/<TASK> -F body=@파일`.
- 하위 이슈가 안 닫혔으면(`closes`가 빠진 경우) 닫는다.
- 실험 작업이었다면 `boostad-experiment` §5(wiki 반영)까지 끝내야 완료다.
- TASK의 마지막 하위 이슈였다면 wiki 「실험 이력 인덱스」의 해당 사례를 갱신한다.

## 5. 핸드오프 (세션을 넘길 때)

로컬 handoff 문서를 만들지 않는다. **TASK 이슈에 코멘트**로 남긴다.

```markdown
### 🔁 핸드오프 (YYYY-MM-DD)
- 완료: ① #11 (PR #19) …
- 진행 중: 브랜치 `…` — 어디까지 했고, 커밋 안 된 것 있음/없음
- 다음: 구체적인 다음 한 걸음
- 결정 대기: 사용자에게 물어볼 것
- 트랩: 이번에 새로 알게 된 함정 (codemap에 반영했는지)
```

`gh issue comment <TASK> -R $R --body-file …`. 다음 세션은 이 코멘트와 TASK 본문부터 읽는다.

## 6. 하지 말 것

- 원본 팀 저장소(boostcampwm2025)에 PR · 이슈를 만들지 않는다.
- 이슈 · PR 본문에 `.env` 값, 로컬 시드 SQL의 이메일 · Google sub, 개인 링크를 넣지 않는다.
- 사용자가 승인하지 않은 PR을 머지하지 않는다.
