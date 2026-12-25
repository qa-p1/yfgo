"""Makes assets/features.json, the list of "Everything it does", from docs/features.md:   python3 tool/features.py"""

import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent


def main():
    out, group = [], None
    for line in (ROOT / "docs/features.md").read_text().splitlines():
        if m := re.match(r"## (\w+): (.+)", line):
            group = dict(id=m[1], title=m[2], list=[])
            out.append(group)
        elif m := re.match(r"- \[([ x])\] \*\*([\w-]+) (.+?)\.?\*\* (.+?) \*How:\* (.+)", line):
            how = m[5]
            net = 2 if "Offline, and better online" in how else 1 if "Offline." in how else 0
            group["list"].append(dict(id=m[2], title=m[3], text=m[4], net=net, done=m[1] == "x"))
    n = sum(len(g["list"]) for g in out)
    assert n == 272, n
    (ROOT / "assets/features.json").write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(n, "features,", sum(f["done"] for g in out for f in g["list"]), "finished")


if __name__ == "__main__":
    main()
