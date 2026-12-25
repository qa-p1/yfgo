"""Makes assets/words/<language>.json from tool/main_words.txt: one line for each language, the words in the order of the first line."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# The same words under another name.
ALSO = {"On foot": "Walk", "By bike": "Cycle", "By car": "Car"}

lines = [l.split("|") for l in (ROOT / "tool/main_words.txt").read_text("utf-8").splitlines() if l.strip()]
keys = lines[0][1:]
parts = lambda s: sorted(re.findall(r"\{\w+\}", s))
for code, *words in lines[1:]:
    assert len(words) == len(keys), code
    all_ = dict(zip(keys, words))
    for k, v in all_.items():
        assert v.strip() == v and v and parts(k) == parts(v), (code, k)
    all_ |= {k: all_[v] for k, v in ALSO.items()}
    all_["1 min"] = all_["{n} min"].replace("{n}", "1")
    text = json.dumps(all_, ensure_ascii=False, indent=1, sort_keys=True)
    (ROOT / f"assets/words/{code}.json").write_text(text + "\n", "utf-8")
print(len(lines) - 1, "languages,", len(keys), "words")
