#!/usr/bin/env python3
"""docs/codemap 검사. 레포 루트에서 실행한다. 문제가 있으면 rc=1.

- 문서마다 `last-synced: <hash> (YYYY-MM-DD)`가 있고, 해시가 git 이력에 있는가
- 상대 링크(.md · #앵커 제외)가 실제 파일을 가리키는가
- 백틱 안의 레포 경로(backend/ · frontend/ · sdk/ · docs/ · …로 시작)가 존재하는가 (glob · 플레이스홀더는 건너뜀)
- [[ ]] 링크가 없는가, 문서가 300줄 이하인가
"""
import os
import re
import subprocess
import sys

ROOT = os.getcwd()
CM = os.path.join(ROOT, "docs", "codemap")
TOPS = ("backend/", "frontend/", "sdk/", "docs/", "nginx/", "redis/", "monitoring/", "mysql/", ".github/", ".claude/", "certs/")
SYNC_RE = re.compile(r"last-synced:\s*`?([0-9a-f]{7,40})`?\s*\((\d{4}-\d{2}-\d{2})\)")
LINK_RE = re.compile(r"\]\(([^)\s]+)\)")
TICK_RE = re.compile(r"`([^`\s]+)`")


def git_has(h: str) -> bool:
    return subprocess.run(["git", "cat-file", "-e", f"{h}^{{commit}}"], cwd=ROOT,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def main() -> int:
    if not os.path.isdir(CM):
        print("docs/codemap 없음 — 레포 루트에서 실행한다")
        return 1
    bad, hashes = [], {}
    docs = sorted(f for f in os.listdir(CM) if f.endswith(".md"))
    for f in docs:
        path = os.path.join(CM, f)
        lines = open(path, encoding="utf-8").read().splitlines()
        if len(lines) > 300:
            bad.append(f"{f}: {len(lines)}줄 — 300줄을 넘으면 쪼갠다")
        m = next((SYNC_RE.search(l) for l in lines[:10] if SYNC_RE.search(l)), None)
        if not m:
            bad.append(f"{f}: 상단 10줄 안에 last-synced: `<hash>` (YYYY-MM-DD) 없음")
        else:
            hashes[f] = m.group(1)
            if not git_has(m.group(1)):
                bad.append(f"{f}: last-synced {m.group(1)}가 git 이력에 없음")
        in_code = False
        for i, line in enumerate(lines, 1):
            if line.lstrip().startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            if "[[" in line and "]]" in line:
                bad.append(f"{f}:{i}: [[ ]] 링크")
            for target in LINK_RE.findall(line):
                if target.startswith(("http://", "https://", "#", "mailto:")):
                    continue
                t = target.split("#")[0]
                if t and not os.path.exists(os.path.normpath(os.path.join(CM, t))):
                    bad.append(f"{f}:{i}: 깨진 상대 링크 → {target}")
            for tok in TICK_RE.findall(line):
                p, _, rest = tok.rstrip(".,:;)").partition(":")
                if rest and not rest[0].isdigit():  # docker 이미지 태그(redis/x:latest) 등 — 경로:줄 이 아님
                    continue
                if not p.startswith(TOPS) or any(c in p for c in "*<>{}$…"):
                    continue
                if not os.path.exists(os.path.join(ROOT, p)):
                    bad.append(f"{f}:{i}: 없는 경로 → {p}")
    idx = hashes.get("00-INDEX.md")
    if idx:
        stale = [f for f, h in hashes.items() if h != idx]
        if stale:
            print(f"[참고] INDEX와 last-synced가 다른 문서 {len(stale)}개 (그 영역은 이후 안 바뀌었다면 정상): {', '.join(stale)}")
    for b in bad:
        print(b)
    print(f"[codemap-check] 문서 {len(docs)}개, 문제 {len(bad)}건")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
