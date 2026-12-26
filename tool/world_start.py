"""Makes assets/world.start: what the app knows of the planet map in assets/world.json before it asks anybody. And assets/world.places,
the list of the places of the same month, as it is on the server.

    python3 tool/world_start.py

It holds the head of the map file, its first directory and the one of zoom 0 to 8, as `Kept::save` in rust/core writes them. After
that, for each other directory: where it lies in the file, and in which part of the world files its pieces are. With it a piece of
a place that was never seen takes three answers one after the other and not seven. Reads about 360 MB. Run it again when
assets/world.json is a newer one."""
import gzip, json, os, struct, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
world = json.load(open(f'{here}/assets/world.json'))['sets']['map']
size, parts = world['part'], world['parts']
places = {}


def curl(*a):
    return subprocess.run(['curl', '-sS', '--retry', '4', '--fail', *a], capture_output=True, check=True).stdout


def read(a, b):
    out = b''
    while a < b:
        n = a // size
        end = min(b, (n + 1) * size)
        if n not in places:
            places[n] = curl('-o', '/dev/null', '-w', '%{redirect_url}', '-r', '0-0', parts[n]).decode()
        out += curl('-r', f'{a - n * size}-{end - 1 - n * size}', places[n])
        a = end
    return out


def number(b, i):
    s = v = 0
    while True:
        c = b[i]
        i += 1
        v |= (c & 127) << s
        s += 7
        if c < 128:
            return v, i


def varint(v):
    out = bytearray()
    while v > 127:
        out.append(v & 127 | 128)
        v >>= 7
    out.append(v)
    return bytes(out)


def directory(raw):
    b = gzip.decompress(raw)
    n, i = number(b, 0)
    cols = []
    for _ in range(4):
        col = []
        for _ in range(n):
            v, i = number(b, i)
            col.append(v)
        cols.append(col)
    out, at, k = [], 0, 0
    for step, run, length, offset in zip(*cols):
        k += step
        at = at if offset == 0 and out else offset - 1
        out.append((k, run, length, at))
        at += length
    return out


front = read(0, 16384)
root_at, root_long, _, _, leaves_at, _, data_at = struct.unpack('<7Q', front[8:64])
root = directory(front[root_at:root_at + root_long])
leaves = [(leaves_at + e[3], e[2]) for e in root if e[1] == 0]

# Many directories in one go: they lie one behind the other.
groups, now = [], []
for at, n in leaves:
    if now and at + n - now[0][0] > 16 << 20:
        groups.append(now)
        now = []
    now.append((at, n))
groups.append(now)
read(leaves_at, leaves_at + 1), read(leaves[-1][0] + leaves[-1][1] - 1, leaves[-1][0] + leaves[-1][1])


def group(l):
    b = read(l[0][0], l[-1][0] + l[-1][1])
    # Pieces that are the same as an earlier one point back to it. The furthest one says where the new ones of this directory are.
    return [(at, max(e[3] for e in directory(b[at - l[0][0]:at - l[0][0] + n]) if e[1])) for at, n in l]


with ThreadPoolExecutor(4) as pool:
    ends = [x for l in pool.map(group, groups) for x in l]

put = lambda b: varint(len(b)) + b
first_at, first_long = leaves[0]
kept = put(world['id'].encode()) + put(front[:root_at + root_long])
kept += put(struct.pack('<Q', first_at)) + put(read(first_at, first_at + first_long))
out, before = struct.pack('<I', len(kept)) + kept, 0
for at, end in ends:
    out += struct.pack('<QH', at, (data_at + (before + end) // 2) // size)
    before = max(before, end)
open(f'{here}/assets/world.start', 'wb').write(out)
places = json.load(open(f'{here}/assets/world.json'))['sets']['places']['list']
open(f'{here}/assets/world.places', 'wb').write(curl('-L', places))
print(len(leaves), 'directories,', len(out), 'bytes', file=sys.stderr)
