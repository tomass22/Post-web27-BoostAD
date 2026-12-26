#!/usr/bin/env bash
# Stop 훅 — 바뀐 패키지만 타입 검사하고, 실패할 때만 block한다. (#15)
# - 변경 감지는 git 기준: develop과 갈라진 지점 이후의 변경(커밋 + 작업 트리) + untracked.
#   Edit/Write뿐 아니라 Bash(sed 등)로 바꾼 파일도 잡힌다. 별도 변경 로그는 두지 않는다.
# - 같은 변경 상태로 이미 검사했으면 다시 돌리지 않는다(.git/claude-typecheck/<패키지>).
# - 같은 변경 상태의 실패는 한 번만 block한다. 못 고치고 다시 멈추면 보내 준다 — 무한 block 방지.
# - lint는 돌리지 않는다(`npm run lint`는 --fix로 파일을 고친다).
set -u
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

cat >/dev/null 2>&1 || true  # stdin(JSON)은 쓰지 않는다 — 반복 block은 상태 지문으로 막는다

base=$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD 2>/dev/null) || exit 0
cache_dir="$(git rev-parse --git-dir)/claude-typecheck"
mkdir -p "$cache_dir" 2>/dev/null || exit 0

# 타입에 영향을 주는 파일만 본다.
is_type_input() { case "$1" in *.ts | *.tsx | *.mts | *.cts | */tsconfig*.json | */package.json) return 0 ;; esac; return 1; }

changed=$( { git diff --name-only "$base" -- 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | sort -u)

failed_report=""
for pkg in backend frontend sdk; do
  files=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in "$pkg"/*) is_type_input "$f" && files+="$f"$'\n' ;; esac
  done <<<"$changed"
  [ -n "$files" ] || continue

  # 변경 상태 지문: 추적 파일 diff + untracked 파일 내용
  untracked=$(git ls-files --others --exclude-standard -- "$pkg" 2>/dev/null)
  state=$( { git diff "$base" -- "$pkg"; [ -n "$untracked" ] && printf '%s\n' "$untracked" | xargs -d '\n' cat 2>/dev/null; } | sha1sum | cut -c1-40)
  cache="$cache_dir/$pkg"
  prev=$(cat "$cache" 2>/dev/null || true)
  [ "${prev#* }" = "$state" ] && continue  # 같은 상태로 이미 통과했거나, 이미 한 번 block했다

  tsc="$pkg/node_modules/.bin/tsc"
  if [ ! -x "$tsc" ]; then
    echo "[typecheck] $pkg: node_modules가 없어 건너뜀 (npm install 필요)" >&2
    continue
  fi
  case "$pkg" in
    frontend) cmd=(node_modules/.bin/tsc -b) ;;
    *) cmd=(node_modules/.bin/tsc --noEmit -p tsconfig.json) ;;
  esac

  out=$(cd "$pkg" && timeout 150 "${cmd[@]}" 2>&1)
  rc=$?
  if [ $rc -eq 0 ]; then
    echo "ok $state" >"$cache"
  else
    echo "fail $state" >"$cache"
    nerr=$(grep -c 'error TS' <<<"$out")
    [ $rc -eq 124 ] && out="(150초 시간 초과)"
    failed_report+="■ ${pkg} (cd ${pkg} && ${cmd[*]}) — 오류 ${nerr}개"$'\n'"$(grep -E 'error TS|시간 초과' <<<"$out" | head -20)"$'\n'
  fi
done

[ -n "$failed_report" ] || exit 0

reason="[typecheck] 바뀐 패키지에서 타입 오류가 났다. 고친 뒤 마무리한다(못 고치면 이유를 사용자에게 알린다).
${failed_report}"
python3 -c 'import json,sys; print(json.dumps({"decision":"block","reason":sys.argv[1]}, ensure_ascii=False))' "$reason" 2>/dev/null \
  || { echo "$reason" >&2; exit 2; }
exit 0
