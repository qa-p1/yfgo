"""Makes assets/countries.json.gz, what is good to know in each country, from Wikidata (CC0) and Wikivoyage (CC BY-SA 4.0).

    python3 tool/countries.py FOLDER DUMP

FOLDER keeps the answer of Wikidata, so a second run asks nobody again. DUMP is enwikivoyage-latest-pages-articles.xml.bz2 from
https://dumps.wikimedia.org/enwikivoyage/latest/.
"""

import bz2
import html
import json
import pathlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
AGENT = {"User-Agent": "yfgo-data/1.0 (+https://github.com/qa-p1/yfgo)"}

FACTS = """
SELECT ?iso ?page ?p ?v WHERE {
  ?c wdt:P297 ?iso.
  OPTIONAL { ?a schema:about ?c; schema:isPartOf <https://en.wikivoyage.org/>; schema:name ?page. }
  OPTIONAL {
    { ?c p:P38 ?s. ?s ps:P38/wdt:P498 ?v. FILTER NOT EXISTS { ?s pq:P582 ?end } FILTER NOT EXISTS { ?s wikibase:rank wikibase:DeprecatedRank } BIND("money" AS ?p) }
    UNION { ?c p:P2852 ?s. ?s ps:P2852 ?n. ?n rdfs:label ?l. FILTER(LANG(?l) = "en") OPTIONAL { ?s pq:P366 ?u. ?u rdfs:label ?ul. FILTER(LANG(?ul) = "en") } FILTER NOT EXISTS { ?s pq:P582 ?end } BIND(CONCAT(?l, "|", COALESCE(?ul, "")) AS ?v) BIND("help" AS ?p) }
    UNION { ?c wdt:P2853/rdfs:label ?v. FILTER(LANG(?v) = "en") BIND("plug" AS ?p) }
    UNION { ?c wdt:P2884 ?v. BIND("volt" AS ?p) }
    UNION { ?c wdt:P1622 ?side. BIND(IF(?side = wd:Q11920728, "left", "right") AS ?v) BIND("side" AS ?p) }
    UNION { ?c wdt:P474 ?v. BIND("call" AS ?p) }
  }
}
"""

# The letters that travellers know plugs by.
PLUGS = {
    "Europlug": "C", "Schuko": "F", "Type E": "E", "NEMA 1-15": "A", "NEMA 5-15": "B", "BS 1363": "G", "BS 546": "DM",
    "AS/NZS 3112": "I", "Type K": "K", "Type L": "L", "SN 441011": "J", "Type H": "H", "IEC 60906-1": "N",
}
HELP = {"police": "police", "fire department": "fire", "firefighter": "fire", "emergency medical services": "doctor", "gendarmerie": "police",
        "municipal police": "police", "Israel Police": "police", "Magen David Adom": "doctor", "Israel Fire and Rescue Services": "fire",
        "": "all", "emergency": "all", "emergency service": "all", "mountain rescue": "mountain"}

# Which parts of a guide are kept, by the names that Wikivoyage gives them.
PARTS = [
    ("tip", re.compile(r"^(tipping|tips?|gratuit.*)$", re.I)),
    ("water", re.compile(r"^((tap |drinking )?water|drinking water.*|water (quality|safety))$", re.I)),
    ("ways", re.compile(r"^(respect|etiquette|respect and .*)$", re.I)),
    ("holidays", re.compile(r"^((public |national )?holidays.*|holidays and .*)$", re.I)),
    ("plug", re.compile(r"^(electricity|electrical.*|power)$", re.I)),
]


def ask(url, keep):
    if keep.exists():
        return keep.read_text()
    for wait in (0, 5, 20, 60):
        time.sleep(wait)
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=AGENT), timeout=90) as r:
                text = r.read().decode()
            keep.write_text(text)
            time.sleep(0.6)
            return text
        except urllib.error.HTTPError as e:
            if e.code not in (429, 503):
                raise
    raise SystemExit(f"{url} does not answer")


def short(text, most=700):
    """Whole sentences, as many as fit."""
    text = re.sub(r"\s+", " ", re.sub(r"\([^()]*listen[^()]*\)", "", text)).strip()
    if len(text) <= most:
        return text
    cut = text[:most]
    end = max(cut.rfind(". "), cut.rfind("! "))
    return cut[: end + 1] if end > most * 0.3 else cut.rsplit(" ", 1)[0] + "…"


def plain(t):
    """Wikitext as words: without templates, links, pictures and notes."""
    t = re.sub(r"<!--.*?-->|<ref[^>/]*/>|<ref.*?</ref>|<gallery.*?</gallery>", "", t, flags=re.S)
    t = re.sub(r"\{\|.*?\|\}", "", t, flags=re.S)
    # Prices and names in templates keep their last words: {{INR|100}} is "INR 100".
    t = re.sub(r"\{\{(?:lang|convert)\|[^|{}]*\|([^|{}]*)[^{}]*\}\}", r"\1", t)
    t = re.sub(r"\{\{([A-Z]{3})\|([^|{}]*)[^{}]*\}\}", r"\1 \2", t)
    for _ in range(5):
        t = re.sub(r"\{\{[^{}]*\}\}", "", t)
    for _ in range(3):
        t = re.sub(r"\[\[(?:File|Image|Category)[^\[\]]*(?:\[\[[^\[\]]*\]\][^\[\]]*)*\]\]", "", t, flags=re.I)
    t = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", t)
    t = re.sub(r"\[(?:https?:)?//\S+ ?([^\]]*)\]", r"\1", t)
    t = re.sub(r"<[^>]+>|''+", "", t)
    t = re.sub(r"^[*#:;]+ *", "", t, flags=re.M)
    return re.sub(r" +([.,;])", r"\1", t.replace("&nbsp;", " ").replace("&mdash;", ", ").replace("—", ", "))


def guides(dump, wanted):
    """The text of each wanted page, through one step of a new name."""
    out, moved = {}, {}
    title, text, on = "", [], False
    with bz2.open(dump, "rt", encoding="utf-8") as f:
        for line in f:
            if m := re.match(r" *<title>(.*)</title>", line):
                title = html.unescape(m[1])
            elif title in wanted:
                if "<redirect title=" in line:
                    moved[title] = html.unescape(re.search(r'title="([^"]*)"', line)[1])
                if "<text" in line:
                    on, line = True, line.split(">", 1)[1]
                if on:
                    text.append(line.split("</text>")[0])
                    if "</text>" in line:
                        out[title], text, on = html.unescape("".join(text)), [], False
    return out, moved


def guide(text):
    out = {}
    title, body = "", []
    heads = list(re.finditer(r"^(=+) *(.+?) *=+ *$", text, re.M))
    for i, h in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(text)
        body = text[h.end() : end].strip()
        for key, name in PARTS:
            if key not in out and name.match(h[2]) and len(body) > 30:
                out[key] = short(body)
    # Where the guide has no part for it, the sentences that speak of it.
    whole = re.sub(r"^=+.*$", "", text, flags=re.M)
    said = re.split(r"(?<=[.!])\s+", whole)
    if "water" not in out:
        l = [s for s in said if re.search(r"\btap ?water\b", s, re.I) and 30 < len(s) < 400]
        if l:
            out["water"] = short(" ".join(l[:3]), 420)
    if "tip" not in out:
        l = [s for s in said if re.search(r"\b(tipping|tips? (is|are)|gratuit(y|ies))\b", s, re.I) and 30 < len(s) < 400]
        if l:
            out["tip"] = short(" ".join(l[:3]), 420)
    return out


def iso_now(iso):
    """Not the letters of countries that are no more."""
    return iso not in {"SU", "DD", "YU", "AN", "CS", "TP", "ZR", "BU", "CP", "CQ", "AC", "TA", "EU", "UK"}


def main():
    folder = pathlib.Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    q = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(FACTS)
    rows = json.loads(ask(q, folder / "facts.json"))["results"]["bindings"]
    all_ = {}
    for r in rows:
        iso = r["iso"]["value"]
        if not re.fullmatch(r"[A-Z]{2}", iso):
            continue
        c = all_.setdefault(iso, {})
        if "page" in r:
            c.setdefault("page", r["page"]["value"])
        if "p" in r and "v" in r:
            l = c.setdefault(r["p"]["value"], [])
            if r["v"]["value"] not in l:
                l.append(r["v"]["value"])
    texts, moved = guides(sys.argv[2], {c["page"] for c in all_.values() if "page" in c})
    for iso, c in sorted(all_.items()):
        c["plug"] = sorted({x for name in c.get("plug", []) for x in PLUGS.get(name, "")})
        help_ = {}
        for x in sorted(c.pop("help", [])):
            number, what = x.split("|")
            if what in HELP:
                help_.setdefault(HELP[what], []).append(number)
        c["help"] = help_
        c["money"] = sorted(c.get("money", []))
        for k in ("volt", "side", "call"):
            c[k] = min(c[k], key=len) if k in c else ""
        if "page" not in c:
            continue
        c["guide"] = guide(plain(texts.get(c["page"], "")))
    out = {k: {a: b for a, b in v.items() if b} for k, v in sorted(all_.items()) if v.get("page") and iso_now(k)}
    raw = folder / "countries.json"
    raw.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")))
    subprocess.run(["gzip", "-9nkf", str(raw)], check=True)
    (ROOT / "assets/countries.json.gz").write_bytes((folder / "countries.json.gz").read_bytes())
    n = lambda k: sum(1 for c in out.values() if k in c)
    g = lambda k: sum(1 for c in out.values() if k in c.get("guide", {}))
    print(len(out), "countries;", {k: n(k) for k in ("help", "plug", "volt", "side", "call", "money")}, {k: g(k) for k, _ in PARTS})
    print(raw.stat().st_size, "bytes,", (ROOT / "assets/countries.json.gz").stat().st_size, "packed")


if __name__ == "__main__":
    main()
