#!/usr/bin/env bash
# SessionStart 훅 — codemap이 HEAD보다 얼마나 뒤처졌는지 알린다. (#12)
# stdout은 세션 컨텍스트에 그대로 들어간다 → 짧게 유지하고, 어떤 경우에도 실패하지 않는다(exit 0).
set -u
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0

index="docs/codemap/00-INDEX.md"

if [ ! -f "$index" ]; then
  echo "[codemap] 아직 없음 (${index}). 구조는 소스를 직접 확인한다."
  exit 0
fi

hash=$(grep -m1 -oE 'last-synced:[[:space:]]*`?[0-9a-f]{7,40}' "$index" | grep -oE '[0-9a-f]{7,40}$')
if [ -z "$hash" ]; then
  echo "[codemap] ${index}에 last-synced 해시가 없어 기준 시점을 알 수 없다."
  exit 0
fi

if ! git cat-file -e "${hash}^{commit}" 2>/dev/null; then
  echo "[codemap] last-synced ${hash}가 이력에 없다 (fetch가 필요하거나 이력이 바뀜). codemap보다 코드를 믿는다."
  exit 0
fi

# codemap과 무관한 파일(codemap 자체 · CLAUDE.md · .claude/)만 바꾼 커밋은 뒤처짐으로 세지 않는다.
excl=(':(exclude)docs/codemap' ':(exclude)CLAUDE.md' ':(exclude).claude')
behind=$(git rev-list --count "${hash}..HEAD" -- . "${excl[@]}" 2>/dev/null || echo 0)
if [ "$behind" = "0" ]; then
  echo "[codemap] 최신 (last-synced ${hash:0:7} 이후 코드 변경 없음). 작업 전에 ${index}부터 읽는다."
  exit 0
fi

# 바뀐 파일을 디렉터리 기준 상위 3단계로 묶어 많이 바뀐 순서로 8개까지 (codemap 자체 변경은 제외)
areas=$(git diff --name-only "${hash}..HEAD" -- . "${excl[@]}" 2>/dev/null \
  | awk -F/ '{ d = NF - 1; if (d > 3) d = 3; if (d == 0) { print "(root)"; next }
              out = $1; for (i = 2; i <= d; i++) out = out "/" $i; print out }' \
  | sort | uniq -c | sort -rn | head -8 \
  | awk '{ printf "%s(%s) ", $2, $1 }')

echo "[codemap] last-synced ${hash:0:7} 이후 ${behind}커밋 뒤처짐. 바뀐 영역: ${areas:-없음}"
echo "[codemap] 이 영역은 codemap보다 코드를 믿는다. 구조를 바꿨다면 작업 끝에 ${index} 매핑표대로 해당 문서와 last-synced를 갱신한다."
exit 0
