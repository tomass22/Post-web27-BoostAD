#!/usr/bin/env python3
"""BoostAD wiki 링크 도우미.

  wiki_link.py "L1‐RTB 성능 벤치마크 리포트"   → 마크다운 절대 URL 링크 출력
  wiki_link.py --url "제목"                   → URL만 출력
  wiki_link.py --check <wiki 디렉터리>         → [[ ]] 링크 · 없는 문서를 가리키는 절대 URL 검사 (문제 있으면 rc=1)

GitHub wiki 규칙: 파일명 = 제목의 공백을 '-'로, URL = 파일명(.md 제외)을 퍼센트 인코딩.
단계 접두어는 U+2010(‐)이다. 일반 하이픈(-)은 화면에서 공백으로 바뀐다.
"""
import os
import re
import sys
from urllib.parse import quote, unquote

BASE = "https://github.com/tomass22/Post-web27-BoostAD/wiki/"
URL_RE = re.compile(re.escape(BASE) + r"([^)\s\"'#>]+)")


def page_name(title: str) -> str:
    name = title.strip().replace(" ", "-")
    if name.endswith(".md"):
        name = name[:-3]
    return name


def url_for(title: str) -> str:
    return BASE + quote(page_name(title), safe="-")


def check(wiki_dir: str) -> int:
    pages = {f[:-3] for f in os.listdir(wiki_dir) if f.endswith(".md")}
    bad = []
    for f in sorted(os.listdir(wiki_dir)):
        if not f.endswith(".md"):
            continue
        text = open(os.path.join(wiki_dir, f), encoding="utf-8").read()
        in_code = False
        for i, line in enumerate(text.splitlines(), 1):
            if line.lstrip().startswith("```"):
                in_code = not in_code
                continue
            if in_code:  # mermaid의 [[ ]] 도형 등 코드 블록은 건너뛴다
                continue
            if "[[" in line and "]]" in line:
                bad.append(f"{f}:{i}: [[ ]] 링크 — 절대 URL로 바꾼다")
            for m in URL_RE.finditer(line):
                target = unquote(m.group(1)).rstrip("/")
                if target and target not in pages:
                    bad.append(f"{f}:{i}: 없는 문서 → {target}")
            if re.search(r"\]\(L\d-", line) or re.search(r"wiki/L\d-", line):
                bad.append(f"{f}:{i}: 단계 접두어에 일반 하이픈 — U+2010(‐)을 쓴다")
    for b in bad:
        print(b)
    print(f"[wiki-check] 문서 {len(pages)}개, 문제 {len(bad)}건")
    return 1 if bad else 0


def main() -> int:
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    if args[0] == "--check":
        return check(args[1] if len(args) > 1 else ".")
    if args[0] == "--url":
        print(url_for(" ".join(args[1:])))
        return 0
    title = " ".join(args)
    print(f"[{title.removesuffix('.md')}]({url_for(title)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
