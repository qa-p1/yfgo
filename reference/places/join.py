"""The same place once: joins Overture places with those of OpenStreetMap.

    python3 join.py delhi.json openstreetmap.json new.json

openstreetmap.json is a list of [name, kind, lon, lat]. new.json gets the places that OpenStreetMap does not have.
For the box of central Delhi: 12,159 new, 2,602 the same as one that was there.
"""
import collections
import json
import math
import re
import sys

CELL = 400  # squares of 1/400 degree


def plain(name):
    return re.sub(r'[^\w]+', ' ', name.lower().replace("'", '').replace('\u2019', '')).strip()


def same(a, b):
    """a and b are (words, lon, lat, name). Close, and most words of the shorter name are in the longer one."""
    if math.hypot((a[1] - b[1]) * 111320 * math.cos(math.radians(a[2])), (a[2] - b[2]) * 110574) >= 170:
        return False
    both, few = a[0] & b[0], min(len(a[0]), len(b[0]))
    if not few or len(both) / few < 0.6:
        return False
    # One common word is only enough if it is the whole name, or a long word.
    return len(both) > 1 or a[3] == b[3] or (few == 1 and len(next(iter(both))) > 4)


def join(overture, osm, sure=0.7):
    cells = collections.defaultdict(list)

    def put(p):
        cells[int(p[1] * CELL), int(p[2] * CELL)].append(p)

    for name, _, lon, lat in (o[:4] for o in osm):
        put((set(plain(name).split()), lon, lat, plain(name)))
    new, twice = [], 0
    for row in sorted(overture, key=lambda r: -(r['confidence'] or 0)):
        name = (row['names']['primary'] or '').strip()
        if (row['confidence'] or 0) < sure or row.get('operating_status') == 'permanently_closed' or not 2 < len(name) < 60:
            continue
        p = (set(plain(name).split()), row['bbox']['xmin'], row['bbox']['ymin'], plain(name))
        x, y = int(p[1] * CELL), int(p[2] * CELL)
        if any(same(p, q) for i in (-1, 0, 1) for j in (-1, 0, 1) for q in cells[x + i, y + j]):
            twice += 1
            continue
        put(p)
        kind = (row.get('taxonomy') or {}).get('primary') or row.get('basic_category') or ''
        new.append([name, kind, round(p[1], 6), round(p[2], 6), row.get('phones'), row.get('websites')])
    return new, twice


if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    a, b = (json.load(open(f, encoding='utf-8')) for f in sys.argv[1:3])
    new, twice = join(a, b)
    json.dump(new, open(sys.argv[3], 'w', encoding='utf-8'), ensure_ascii=False)
    print(len(new), 'new,', twice, 'the same as another')
