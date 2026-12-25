"""Makes the GTFS file of the test region: the stations of Delhi Metro inside it and their order are the real ones, as in
`prototype/source/engine.js`. The times are not: every line comes "about every 5 minutes", counted from the distances.
`python3 tool/test_times.py out.zip`, then `make_times` of the bridge makes `test/region/delhi/times.yft` of it."""
import json, math, re, sys, zipfile

js = open('prototype/source/engine.js').read()
m = re.search(r'const M = \{(.*?)\};', js, re.S)[1]
M = {(a or b).strip(): (float(x), float(y)) for a, b, x, y in re.findall(r"(?:'([^']+)'|([\w]+)): \[([\d.]+), ([\d.]+)\]", m)}
L = {n: (c, re.findall(r"'([^']+)'", s)) for n, c, s in re.findall(r"(\w+): \['#(\w+)', \[(.*?)\]\]", re.search(r'const LINES = \{(.*?)\};', js, re.S)[1])}
ids = {n: 'DM%d' % i for i, n in enumerate(M)}


def far(a, b):
    k = math.cos(math.radians(28.6))
    return math.hypot((a[0] - b[0]) * 111320 * k, (a[1] - b[1]) * 110574)


def clock(s):
    return '%02d:%02d:%02d' % (s // 3600, s // 60 % 60, s % 60)


trips, times, often = [], [], []
for n, (colour, stops) in L.items():
    for way, l in enumerate([stops, stops[::-1]]):
        t = f'{n}{way}'
        trips.append(f'{n},all,{t},{l[-1]},{way}')
        at = 6 * 3600
        for i, s in enumerate(l):
            if i:
                at += round(far(M[l[i - 1]], M[s]) / 10.5 / 5) * 5 + 20
            times.append(f'{t},{clock(at)},{clock(at + (20 if 0 < i < len(l) - 1 else 0))},{ids[s]},{i + 1}')
            at += 20 if 0 < i < len(l) - 1 else 0
        often.append(f'{t},05:30:00,23:10:00,300,0')
files = {
    'agency.txt': ['agency_id,agency_name,agency_url,agency_timezone', 'dmrc,Delhi Metro Rail Corporation,https://delhimetrorail.com,Asia/Kolkata'],
    'stops.txt': ['stop_id,stop_name,stop_lat,stop_lon'] + [f'{ids[n]},{n},{y},{x}' for n, (x, y) in M.items()],
    'routes.txt': ['route_id,agency_id,route_short_name,route_long_name,route_type,route_color'] + [f'{n},dmrc,{n} Line,,1,{c}' for n, (c, _) in L.items()],
    'trips.txt': ['route_id,service_id,trip_id,trip_headsign,direction_id'] + trips,
    'stop_times.txt': ['trip_id,arrival_time,departure_time,stop_id,stop_sequence'] + times,
    'frequencies.txt': ['trip_id,start_time,end_time,headway_secs,exact_times'] + often,
    'calendar.txt': ['service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date', 'all,1,1,1,1,1,1,1,20260101,20351231'],
}
with zipfile.ZipFile(sys.argv[1], 'w', zipfile.ZIP_DEFLATED) as z:
    for n, l in files.items():
        z.writestr(n, '\n'.join(l) + '\n')
print(len(M), {k: len(v[1]) for k, v in L.items()})
