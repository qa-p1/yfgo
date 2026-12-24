// The thinking part of the prototype: streets, routes, search, sun and address codes. No page code in here.
// Everything is worked out from data/roads.json and data/places.json, which are cut from OpenStreetMap.
const R = Math.PI / 180, KX = Math.cos(28.62 * R) * 111320, KY = 110574;
const dist = (a, b) => Math.hypot((a[0] - b[0]) * KX, (a[1] - b[1]) * KY);
const bearing = (a, b) => (Math.atan2((b[0] - a[0]) * KX, (b[1] - a[1]) * KY) / R + 360) % 360;
const move = (a, deg, m) => [a[0] + Math.sin(deg * R) * m / KX, a[1] + Math.cos(deg * R) * m / KY];
const lineLength = (l) => l.reduce((s, p, i) => s + (i ? dist(l[i - 1], p) : 0), 0);

class Heap { // smallest first
  constructor() { this.k = []; this.v = []; }
  get size() { return this.k.length; }
  push(k, v) { const { k: K, v: V } = this; let i = K.length; K.push(k); V.push(v); while (i) { const p = (i - 1) >> 1; if (K[p] <= k) break; K[i] = K[p]; V[i] = V[p]; i = p; } K[i] = k; V[i] = v; }
  pop() { const { k: K, v: V } = this, r = V[0]; this.top = K[0]; const k = K.pop(), v = V.pop(), n = K.length; if (n) { let i = 0; for (;;) { let c = 2 * i + 1; if (c >= n) break; if (c + 1 < n && K[c + 1] < K[c]) c++; if (K[c] >= k) break; K[i] = K[c]; V[i] = V[c]; i = c; } K[i] = k; V[i] = v; } return r; }
}

/** How fast each kind of street is, in km/h. Kinds that are missing are not allowed. */
const SPEED = {
  car: { motorway: 70, motorway_link: 40, trunk: 44, trunk_link: 30, primary: 33, primary_link: 26, secondary: 29, secondary_link: 24, tertiary: 24, tertiary_link: 20, unclassified: 20, residential: 16, living_street: 9, service: 10, alley: 7 },
  bike: { trunk: 15, trunk_link: 14, primary: 16, primary_link: 15, secondary: 16, secondary_link: 15, tertiary: 16, tertiary_link: 15, unclassified: 16, residential: 15, living_street: 12, service: 12, alley: 9, cycleway: 18, path: 11, track: 11, pedestrian: 7 },
};
SPEED.moto = Object.fromEntries(Object.entries(SPEED.car).map(([k, v]) => [k, v * (v < 30 ? 1.35 : 1.12)]));
SPEED.walk = Object.fromEntries('trunk trunk_link primary primary_link secondary secondary_link tertiary tertiary_link unclassified residential living_street service alley pedestrian cycleway footway sidewalk crossing path steps track corridor busway'.split(' ').map((k) => [k, k === 'steps' ? 2.6 : 4.8]));
const LOUD = /trunk|primary|motorway/, MID = /secondary|tertiary/, SMALL = /footway|path|pedestrian|cycleway|living|alley|track/;
/** How much longer a street feels, by what somebody wants. 1 is no difference. */
const WISH = {
  fast: () => 1, short: () => 1,
  quiet: (k) => LOUD.test(k) ? 3.4 : MID.test(k) ? 1.9 : SMALL.test(k) ? 0.8 : 1.05,
  lit: (k) => SMALL.test(k) ? 3 : LOUD.test(k) ? 0.9 : MID.test(k) ? 0.85 : 1.2,
  steps: (k) => k === 'steps' ? 1e4 : k === 'crossing' ? 1.2 : 1,
  // A street that runs across the light has shade on one side. Small ones have more of it.
  shade: (k, dir, sun) => (0.75 + 1.3 * Math.abs(Math.cos((dir - sun) * R))) * (LOUD.test(k) ? 1.7 : SMALL.test(k) ? 0.75 : 1),
};

class Streets {
  constructor(d, h) {
    const [X, Y] = d.origin; this.names = d.names; this.kinds = d.kinds; this.h = h; this.pos = []; this.roads = []; this.out = [];
    for (const [a, b, k, n, f, flat] of d.roads) {
      const line = []; let x = 0, y = 0; for (let i = 0; i < flat.length; i += 2) { x += flat[i]; y += flat[i + 1]; line.push([X + x / 1e5, Y + y / 1e5]); }
      const id = this.roads.length; this.pos[a] ??= line[0]; this.pos[b] ??= line[line.length - 1];
      this.roads.push({ id, a, b, kind: d.kinds[k], name: d.names[n], one: !!(f & 1), line, len: Math.max(0.5, lineLength(line)), dir: bearing(line[0], line[line.length - 1]) });
      (this.out[a] ??= []).push(id); (this.out[b] ??= []).push(id);
    }
    this.total = this.roads.reduce((s, r) => s + r.len, 0);
    this.grid = new Map(); this.pos.forEach((p, i) => { const k = this.cell(p); this.grid.has(k) ? this.grid.get(k).push(i) : this.grid.set(k, [i]); });
  }
  cell(p) { return Math.floor(p[0] * 500) + ',' + Math.floor(p[1] * 500); }
  /** The crossing nearest to a point that this way of moving can use. */
  near(p, mode = 'walk') {
    const gx = Math.floor(p[0] * 500), gy = Math.floor(p[1] * 500), V = SPEED[mode]; let best = -1, bd = 1e9;
    for (let r = 0; r < 9 && (best < 0 || r < 2); r++) for (let i = -r; i <= r; i++) for (let j = -r; j <= r; j++) { if (Math.max(Math.abs(i), Math.abs(j)) !== r) continue; for (const n of this.grid.get((gx + i) + ',' + (gy + j)) || []) { const d = dist(p, this.pos[n]); if (d < bd && this.out[n].some((e) => V[this.roads[e].kind] && !(mode === 'car' && /service|alley/.test(this.roads[e].kind)))) { bd = d; best = n; } } }
    return best;
  }
  cost(r, mode, wish, sun, used) { const v = SPEED[mode][r.kind]; if (!v) return 0; return (wish === 'short' ? r.len / 5 : r.len / (v / 3.6)) * WISH[wish](r.kind, r.dir, sun) * (used?.has(r.id) ? 4 : 1); }
  /** From one point to the other. Answers null when there is no way. */
  route(from, to, { mode = 'walk', wish = 'fast', sun = 220, used, block } = {}) {
    const s = this.near(from, mode), t = this.near(to, mode); if (s < 0 || t < 0) return null;
    const g = new Map([[s, 0]]), via = new Map(), done = new Set(), q = new Heap(), T = this.pos[t], top = wish === 'short' ? 5 : (mode === 'walk' ? 4.8 : mode === 'bike' ? 18 : 80) / 3.6, est = (n) => dist(this.pos[n], T) / top * 0.72; q.push(est(s), s);
    while (q.size) {
      const n = q.pop(); if (done.has(n)) continue; done.add(n); if (n === t) break;
      for (const e of this.out[n]) { const r = this.roads[e]; if (block?.has(e)) continue; const m = r.a === n ? r.b : r.a; if (r.one && mode !== 'walk' && r.a !== n) continue; const c = this.cost(r, mode, wish, sun, used); if (!c) continue; const d = g.get(n) + c + (mode !== 'walk' && this.out[m].length > 3 ? 3 : 0); if (d < (g.get(m) ?? 1e12)) { g.set(m, d); via.set(m, e); q.push(d + est(m), m); } }
    }
    if (!g.has(t)) return null;
    const steps = []; for (let n = t; n !== s;) { const r = this.roads[via.get(n)]; steps.unshift({ r, back: r.b !== n }); n = r.b === n ? r.a : r.b; }
    return this.finish(steps, mode, from, to);
  }
  finish(steps, mode, from, to) {
    const line = []; let len = 0, sec = 0; const turns = []; let prev = null, at = 0;
    for (const { r, back } of steps) {
      const l = back ? [...r.line].reverse() : r.line, inn = bearing(l[0], l[Math.min(1, l.length - 1)]);
      if (prev) { const a = ((inn - prev.out + 540) % 360) - 180, n = back ? r.b : r.a, real = this.out[n].length > 2; if (real && (Math.abs(a) > 32 || (r.name && prev.name && r.name !== prev.name))) turns.push({ at: len, p: l[0], angle: a, name: r.name, kind: r.kind }); }
      line.push(...(line.length ? l.slice(1) : l)); len += r.len; sec += r.len / (SPEED[mode][r.kind] / 3.6); prev = { out: bearing(l[Math.max(0, l.length - 2)], l[l.length - 1]), name: r.name };
    }
    // Two turns within a few steps are one.
    const t2 = turns.filter((t, i) => !i || t.at - turns[i - 1].at > 18 || Math.abs(t.angle) > 60);
    sec += mode === 'walk' ? 0 : t2.length * (mode === 'car' ? 9 : 4); const hs = line.map((p) => this.height(p)); let up = 0; for (let i = 1; i < hs.length; i++) up += Math.max(0, hs[i] - hs[i - 1]) * 0.6;
    return { mode, line: [from, ...line, to], len: len + dist(from, line[0] || to), min: Math.max(1, sec / 60), turns: t2, up: Math.round(up), ids: steps.map((s) => s.r.id), kinds: steps.map((s) => [s.r.kind, s.r.len]) };
  }
  through(pts, o = {}) { const parts = []; const used = o.loop ? new Set() : undefined; for (let i = 1; i < pts.length; i++) { const r = this.route(pts[i - 1], pts[i], { ...o, used }); if (!r) return null; r.ids.forEach((e) => used?.add(e)); parts.push(r); } let at = 0; const turns = []; for (const p of parts) { p.turns.forEach((t) => turns.push({ ...t, at: t.at + at })); at += p.len; } return { mode: o.mode || 'walk', line: parts.flatMap((p) => p.line), len: at, min: parts.reduce((s, p) => s + p.min, 0), up: parts.reduce((s, p) => s + p.up, 0), ids: parts.flatMap((p) => p.ids), kinds: parts.flatMap((p) => p.kinds), turns, legs: parts }; }
  /** Minutes to every crossing within a limit. */
  reach(from, mode = 'walk', limit = 20, wish = 'fast') {
    const s = this.near(from, mode), g = new Map([[s, 0]]), done = new Set(), q = new Heap(); q.push(0, s);
    while (q.size) { const n = q.pop(); if (done.has(n)) continue; done.add(n); for (const e of this.out[n]) { const r = this.roads[e], m = r.a === n ? r.b : r.a; if (r.one && mode !== 'walk' && r.a !== n) continue; const c = this.cost(r, mode, wish, 220); if (!c) continue; const d = g.get(n) + c / 60 + (mode === 'car' && this.out[m].length > 3 ? 0.05 : 0); if (d <= limit && d < (g.get(m) ?? 1e9)) { g.set(m, d); q.push(d, m); } } }
    return g;
  }
  reached(g, mode, limit) { const f = []; for (const r of this.roads) { const a = g.get(r.a), b = g.get(r.b); if (a === undefined && b === undefined || !SPEED[mode][r.kind]) continue; const m = Math.min(a ?? 1e9, b ?? 1e9); if (m <= limit) f.push({ type: 'Feature', properties: { m }, geometry: { type: 'LineString', coordinates: r.line } }); } return { type: 'FeatureCollection', features: f }; }
  minutesTo(g, p) { const n = this.near(p, 'walk'); return g.get(n); }
  /** A round that starts and ends here. `turn` gives another one each time. */
  loop(from, minutes, turn = 0, wish = 'quiet') { const want = minutes / 60 * 4800; let r = want / 7.2, best = null; for (let i = 0; i < 4; i++) { const c = move(from, turn, r), pts = [from, move(c, turn + 250, r), move(c, turn, r), move(c, turn + 110, r), from], x = this.through(pts, { mode: 'walk', wish, loop: 1 }); if (!x) { r *= 0.8; continue; } if (!best || Math.abs(x.len - want) < Math.abs(best.len - want)) best = x; if (Math.abs(x.len / want - 1) < 0.06) break; r *= want / x.len; } return best; }
  /** A run in the shape of something: laid on the streets in several sizes and turns, the closest one wins. */
  shape(center, pts, km) { let best = null; let fitk = 1; for (const k of [0.9, 1.05, 0]) for (const rot of [-8, 0, 8]) { const per = pts.reduce((s, p, i) => s + (i ? Math.hypot(p[0] - pts[i - 1][0], p[1] - pts[i - 1][1]) : 0), 0), m = km * 1000 / per / 1.28 * (k || fitk), t = rot * R, want = pts.map(([x, y]) => [center[0] + (x * Math.cos(t) - y * Math.sin(t)) * m / KX, center[1] + (x * Math.sin(t) + y * Math.cos(t)) * m / KY]); const r = this.through(want, { mode: 'walk', wish: 'short' }); if (!r) continue; if (k && rot === 0) fitk = k * Math.max(0.45, km * 1000 / r.len); const off = r.line.reduce((s, p) => s + Math.min(...want.map((w, i) => i ? toLine(p, want[i - 1], w) : 1e9)), 0) / r.line.length + Math.abs(r.len / 1000 - km) * 12; if (!best || off < best.off) best = { ...r, off, want }; } return best; }
  /** The best order for several stops. Exact, because there are few. */
  order(pts, mode, back) { const n = pts.length, D = pts.map((a) => pts.map((b) => a === b ? 0 : this.route(a, b, { mode })?.min ?? 999)); let best = [1e9]; const go = (l, left, t) => { if (t >= best[0]) return; if (!left.length) { const x = t + (back ? D[l[l.length - 1]][0] : 0); if (x < best[0]) best = [x, l]; return; } left.forEach((k, i) => go([...l, k], left.filter((_, j) => j !== i), t + D[l[l.length - 1]][k])); }; go([0], [...Array(n - 1)].map((_, i) => i + 1), 0); let asked = 0; for (let i = 1; i < n; i++) asked += D[i - 1][i]; return { order: best[1], min: best[0], asked: asked + (back ? D[n - 1][0] : 0) }; }
  height(p) { const { box: [a, b, c, d], n, h } = this.h, x = Math.max(0, Math.min(n - 1.001, (p[0] - a) / (c - a) * (n - 1))), y = Math.max(0, Math.min(n - 1.001, (p[1] - b) / (d - b) * (n - 1))), i = x | 0, j = y | 0, u = x - i, v = y - j; return h[j][i] * (1 - u) * (1 - v) + h[j][i + 1] * u * (1 - v) + h[j + 1][i] * (1 - u) * v + h[j + 1][i + 1] * u * v; }
}
const toLine = (p, a, b) => { const ax = (p[0] - a[0]) * KX, ay = (p[1] - a[1]) * KY, bx = (b[0] - a[0]) * KX, by = (b[1] - a[1]) * KY, t = Math.max(0, Math.min(1, (ax * bx + ay * by) / (bx * bx + by * by || 1))); return Math.hypot(ax - bx * t, ay - by * t); };
const along = (line, m) => { let s = 0; for (let i = 1; i < line.length; i++) { const d = dist(line[i - 1], line[i]); if (s + d >= m) { const k = d ? (m - s) / d : 0; return { p: [line[i - 1][0] + (line[i][0] - line[i - 1][0]) * k, line[i - 1][1] + (line[i][1] - line[i - 1][1]) * k], dir: bearing(line[i - 1], line[i]), i }; } s += d; } return { p: line[line.length - 1], dir: bearing(line[Math.max(0, line.length - 2)], line[line.length - 1]), i: line.length }; };
const inside = (p, ring) => { let c = false; for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) if (ring[i][1] > p[1] !== ring[j][1] > p[1] && p[0] < (ring[j][0] - ring[i][0]) * (p[1] - ring[i][1]) / (ring[j][1] - ring[i][1]) + ring[i][0]) c = !c; return c; };
const areaOf = (ring) => Math.abs(ring.reduce((s, p, i) => { const q = ring[(i + 1) % ring.length]; return s + (p[0] * q[1] - q[0] * p[1]); }, 0)) / 2 * KX * KY;

// Places

const GROUPS = {
  coffee: ['cafe', 'coffee'], food: ['restaurant', 'fast_food', 'food_court', 'ice_cream', 'bakery', 'confectionery', 'dairy'], drink: ['bar', 'pub', 'alcohol'], metro: ['station', 'subway_entrance'], bus: ['bus_stop', 'bus_station'], cash: ['atm', 'bank', 'bureau_de_change'], medicine: ['pharmacy'], doctor: ['hospital', 'clinic', 'doctors'], police: ['police'], toilet: ['toilets'], water: ['drinking_water', 'fountain', 'water'], fuel: ['fuel'], charge: ['charging_station'], bike: ['bicycle_rental', 'bicycle', 'bicycle_parking', 'bicycle_repair_station'], parking: ['parking'], park: ['park', 'garden', 'playground', 'nature_reserve', 'protected_area'], sight: ['attraction', 'monument', 'memorial', 'archaeological_site', 'castle', 'viewpoint', 'city_gate', 'artwork', 'ruins', 'tomb', 'fort'], museum: ['museum', 'gallery', 'arts_centre', 'theatre', 'cinema'], worship: ['place_of_worship', 'religious'], stay: ['hotel', 'hostel', 'guest_house'], school: ['school', 'college', 'university', 'prep_school', 'library', 'kindergarten'], market: ['marketplace', 'mall', 'supermarket', 'convenience', 'department_store'], shop: ['clothes', 'shoes', 'jewelry', 'books', 'gift', 'electronics', 'mobile_phone', 'bag', 'tailor', 'optician', 'stationery', 'hardware', 'fashion_accessories', 'copyshop', 'appliance', 'travel_agency', 'trade', 'retail'], post: ['post_office', 'post_box'], gym: ['fitness_centre', 'gym'], salon: ['hairdresser', 'beauty', 'massage'],
};
const GROUP = { neighbourhood: 'area' }; for (const [g, l] of Object.entries(GROUPS)) for (const k of l) GROUP[k] = g;
const LOOKS_LIKE = { coffee: ['coffee', '#A0643C'], food: ['forkKnife', '#E0662B'], drink: ['wine', '#B0467A'], metro: ['train', '#2F6FED'], bus: ['bus', '#3D86C6'], cash: ['money', '#3F8F5B'], medicine: ['pill', '#2FA36B'], doctor: ['firstAidKit', '#DB4545'], police: ['policeCar', '#4A5FB5'], toilet: ['toilet', '#4B7BB8'], water: ['drop', '#2C93CF'], fuel: ['gasPump', '#7A6AC2'], charge: ['chargingStation', '#1F9E75'], bike: ['bicycle', '#2E9E63'], parking: ['car', '#4D79C7'], park: ['tree', '#3E9B4F'], sight: ['camera', '#C2831F'], museum: ['bank', '#9C6A3A'], worship: ['handsPraying', '#A9792B'], stay: ['bed', '#8763B8'], school: ['graduationCap', '#5F7FA8'], market: ['shoppingCart', '#C75C87'], shop: ['handbag', '#B96A93'], post: ['envelope', '#C24A3A'], gym: ['personSimpleRun', '#3C7FA0'], salon: ['scissors', '#A85FA0'], area: ['buildings', '#5E6B7C'], other: ['mapPin', '#7D8790'] };
const WORDS = { coffee: 'cafe cafes coffee chai tea', food: 'food restaurant restaurants eat lunch dinner breakfast dosa', metro: 'metro subway', bus: 'bus buses', cash: 'atm atms bank banks cash money', medicine: 'pharmacy pharmacies chemist medicine plaster', doctor: 'hospital hospitals doctor clinic', police: 'police', toilet: 'toilet toilets loo washroom', water: 'water fountain', fuel: 'petrol fuel gas diesel', charge: 'charger chargers charging', bike: 'bicycle bike bikes', parking: 'parking', park: 'park parks garden gardens trail trails', sight: 'sight sights monument monuments', museum: 'museum museums gallery theatre cinema', worship: 'temple temples mosque church gurdwara', stay: 'hotel hotels hostel', school: 'school schools library college', market: 'market markets supermarket mall', shop: 'shop shops', drink: 'bar bars pub', post: 'post', gym: 'gym gyms fitness', salon: 'salon salons parlour barber spa haircut' };
const LOCAL_WORDS = { coffee: 'chai kaapi', food: 'khana dhaba biryani thali chaat momos tiffin', medicine: 'dawai dawa medical', worship: 'mandir masjid gurudwara dargah', water: 'paani pani', market: 'bazaar bazar kirana', fuel: 'pump cng', cash: 'paisa', toilet: 'sulabh bathroom', school: 'vidyalaya' };
const BYWORD = {}; for (const [g, l] of Object.entries(LOCAL_WORDS)) for (const w of l.split(' ')) BYWORD[w] = g; for (const [g, l] of Object.entries(WORDS)) for (const w of l.split(' ')) BYWORD[w] = g;
const plain = (s) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/['’.]/g, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
/** Words that sound alike become the same: plase and place, choury and chowri. */
const sound = (w) => w.replace(/ph/g, 'f').replace(/[ckq]+/g, 'k').replace(/[sz]+/g, 's').replace(/s(?=e$)/, 's').replace(/ks/g, 's').replace(/[wv]+/g, 'v').replace(/[aeiouy]+/g, (m, i) => i ? '' : 'a').replace(/h/g, '').replace(/(.)\1+/g, '$1');
const thirds = (s) => { const t = '  ' + s + ' ', o = new Set(); for (let i = 0; i < t.length - 2; i++) o.add(t.slice(i, i + 3)); return o; };

class Places {
  constructor(rows) {
    this.all = rows.map(([n, k, x, y, h, src], i) => ({ i, n, k, p: [x, y], h, g: src ? k : GROUP[k] || 'other', src, w: plain(n) }));
    this.three = new Map(); this.all.forEach((a) => { a.t = thirds(a.w); a.s = a.w.split(' ').map((w) => sound(w)); for (const t of a.t) this.three.has(t) ? this.three.get(t).push(a.i) : this.three.set(t, [a.i]); });
  }
  named(n, g) { const w = plain(n), l = this.all.filter((a) => a.w === w); return l.find((a) => a.g === g) || l.find((a) => !/bus|metro/.test(a.g)) || this.find(n, ME, 6).find((a) => !/bus/.test(a.g)) || l[0]; }
  of(g) { return this.all.filter((a) => a.g === g); }
  near(g, p, n = 20) { return this.of(g).map((a) => ({ ...a, d: dist(a.p, p) })).sort((a, b) => a.d - b.d).slice(0, n); }
  find(q, from, max = 25, all) {
    const w = plain(q); if (!w) return []; const qt = thirds(w), hit = new Map(), qs = w.split(' ').map((x) => sound(x)).filter((x) => x.length > 1);
    for (const t of qt) for (const i of this.three.get(t) || []) hit.set(i, (hit.get(i) || 0) + 1);
    if (qs.length) for (const a of this.all) if (qs.every((s) => a.s.includes(s))) hit.set(a.i, Math.max(hit.get(a.i) || 0, qt.size * 0.62));
    const o = []; for (const [i, c] of hit) { const a = this.all[i]; let s = c / qt.size; if (s < 0.45) continue; if (a.w.startsWith(w)) s += 0.6; else if (a.w.includes(' ' + w)) s += 0.35; if (a.w === w) s += 0.7; s += /sight|museum|metro|park|market/.test(a.g) ? 0.25 : /bus/.test(a.g) ? -0.45 : 0; s -= Math.min(0.3, dist(a.p, from) / 30000) + Math.min(0.25, a.w.length / 200); o.push({ ...a, s, d: dist(a.p, from) }); }
    o.sort((a, b) => b.s - a.s); if (all) return o.slice(0, max); const seen = new Set(); return o.filter((a) => { const k = a.w + a.g; if (seen.has(k) && a.g !== 'cash') return false; seen.add(k); return true; }).slice(0, max);
  }
}
// A few places of the wide world, to show that they stay out of the way. [name, where, lon, lat, how known 0 to 1]
const WORLD = [['Delhi', 'New York, USA', -74.92, 42.28, .3], ['Delhi', 'Louisiana, USA', -91.49, 32.46, .25], ['Delhi', 'California, USA', -120.78, 37.43, .25], ['Delhi', 'Ontario, Canada', -80.5, 42.85, .25], ['Lodi', 'California, USA', -121.27, 38.13, .4], ['Paris', 'France', 2.352, 48.857, 1], ['Paris', 'Texas, USA', -95.56, 33.66, .35], ['London', 'United Kingdom', -.127, 51.507, 1], ['London', 'Ontario, Canada', -81.25, 42.98, .5], ['New York', 'USA', -74.006, 40.713, 1], ['Central Park', 'New York, USA', -73.966, 40.782, .85], ['Tokyo', 'Japan', 139.69, 35.69, 1], ['Dubai', 'United Arab Emirates', 55.27, 25.2, .95], ['Jaipur', 'Rajasthan', 75.787, 26.912, .9], ['Agra', 'Uttar Pradesh', 78.008, 27.177, .85], ['Taj Mahal', 'Agra, Uttar Pradesh', 78.042, 27.175, 1], ['Amritsar', 'Punjab', 74.872, 31.634, .85], ['Golden Temple', 'Amritsar, Punjab', 74.876, 31.62, .95], ['Chandigarh', 'Punjab and Haryana', 76.779, 30.733, .85], ['Manali', 'Himachal Pradesh', 77.189, 32.243, .8], ['Mumbai', 'Maharashtra', 72.877, 19.076, 1], ['Bengaluru', 'Karnataka', 77.594, 12.972, .95], ['Goa', 'India', 74.124, 15.3, .9], ['Rajpath', 'Ahmedabad, Gujarat', 72.51, 23.04, .2], ['Park', 'Kansas, USA', -100.36, 39.11, .1]];
const REACH = { coffee: 1500, food: 1800, cash: 1200, medicine: 1500, toilet: 900, water: 900, bus: 700, shop: 1800, metro: 2500, sight: 12000, museum: 12000, park: 5000, market: 5000, stay: 5000, area: 20000 };
const HOURFIT = (g, h) => ({ coffee: h < 12 || (h > 15 && h < 19), food: (h > 11.5 && h < 15) || h > 18.5, park: h > 5 && h < 18.5, sight: h > 6 && h < 18, drink: h > 18 }[g] ? 1 : 0);
/** Finds places the way a person here means it: words, nearness for the kind, fame, habit and hour. */
function smartFind(q, places, { at, hour, yours = [], known = {}, max = 12, bounds } = {}) {
  const w = plain(q); if (!w) return { near: [], far: [], kinds: [] }; let l = places.find(q, at, 160, 1); const qw = w.split(' ');
  if (w.length < 6) { const seen = new Set(l.map((a) => a.i)); for (const a of places.all) if (!seen.has(a.i) && (' ' + a.w).includes(' ' + w)) l.push({ ...a, s: 0.5, d: dist(a.p, at) }); }
  if (bounds) l = l.filter((a) => a.p[0] > bounds[0] && a.p[0] < bounds[2] && a.p[1] > bounds[1] && a.p[1] < bounds[3]);
  for (const a of l) { const text = a.w === w ? 1 : a.w.startsWith(w) ? 0.92 : (' ' + a.w).includes(' ' + w) ? 0.8 : 0.76 * qw.reduce((s, x) => s + Math.max(...a.w.split(' ').map((y) => like(x, y))), 0) / qw.length ** 1, near = Math.exp(-a.d / (REACH[a.g] || 2500)), fame = known[a.n] ? 1 : { sight: 0.35, area: 0.8, museum: 0.4, metro: 0.5, park: 0.3, market: 0.35 }[a.g] || 0.1, you = yours.includes(a.n) ? 1 : 0, now = (openAt(a, hour) ? 0.5 : 0) + 0.5 * HOURFIT(a.g, hour); a.why = { text, near, fame, you, now }; a.score = text * 0.46 + near * 0.22 + fame * 0.18 + you * 0.09 + now * 0.05 - (a.g === 'bus' ? 0.16 : 0) - (a.k === 'subway_entrance' ? 0.12 : 0); }
  l.sort((a, b) => b.score - a.score); const by = new Map(), near = []; for (const a of l) { const k = a.w + a.g, o = by.get(k); if (o) { o.more = (o.more || 0) + 1; (o.all ??= [o]).push(a); if (a.d < o.d && !a.used) { o.d = a.d; o.p = a.p; o.i = a.i; } } else { by.set(k, a); near.push(a); } }
  const far = WORLD.map(([n, where, x, y, f]) => { const p = plain(n), t = p === w ? 1 : w.length > 2 && p.startsWith(w) ? 0.85 : 0; return t ? { n, where, p: [x, y], fame: f, text: t, km: globe(at, [x, y]) } : null; }).filter(Boolean).sort((a, b) => b.text * 0.5 + b.fame - a.text * 0.5 - a.fame - (b.km - a.km) / 4e4);
  const best = Math.max(0, ...near.map((a) => a.why.text)), lead = far[0] && far[0].text === 1 && (best < 0.8 ? far[0].fame >= 0.8 : far[0].fame >= 0.95) || (far[0]?.fame >= 0.9 && best < 0.7) ? far.shift() : null;
  const kinds = w.length < 2 ? [] : Object.entries(BYWORD).filter(([x]) => x.startsWith(w)).map(([, g]) => g).filter((g, i, a) => a.indexOf(g) === i).slice(0, 2);
  return { near: near.slice(0, max), far: far.slice(0, 5), lead, kinds };
}
/** How alike two words are, 0 to 1, by the letters that must change. */
const like = (a, b) => { let p = [...Array(b.length + 1).keys()]; for (let i = 1; i <= a.length; i++) { const c = [i]; for (let j = 1; j <= b.length; j++) c[j] = Math.min(p[j] + 1, c[j - 1] + 1, p[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1)); p = c; } return Math.max(0, 1 - p[b.length] / Math.max(a.length, b.length)) ** 1.4; };
const globe = (a, b) => { const x = Math.sin((b[1] - a[1]) * R / 2) ** 2 + Math.cos(a[1] * R) * Math.cos(b[1] * R) * Math.sin((b[0] - a[0]) * R / 2) ** 2; return 12742 * Math.asin(Math.sqrt(x)); };
/** Opening hours in the prototype are made up, the same every time for one place. */
const hoursOf = (a) => { const s = a.i * 7919 % 10; const H = { coffee: [8, 23], food: [11, 23], cash: [10, 16], medicine: [8, 23], doctor: [0, 24], police: [0, 24], toilet: [6, 22], museum: [10, 18], park: [5, 20], sight: [s % 2 ? 6 : 7, 18.5], market: [10, 21], shop: [10.5, 20.5], gym: [6, 22], salon: [10, 20.5], stay: [0, 24], worship: [5, 22], metro: [5.5, 23.5], fuel: [0, 24], school: [8, 15], drink: [17, 24.9] }[a.g]; return H ? [H[0], H[1] - (H[1] < 24 && s > 7 ? 1 : 0)] : null; };
const openAt = (a, h) => { const x = hoursOf(a); return !x || h >= x[0] && h < x[1]; };
const clock = (h) => { h = (h + 24) % 24; const m = Math.round(h * 60) % 1440; return String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0'); };

/** Turns a sentence into places. Says in words what it understood. */
function understand(q, places, streets, me, hour) {
  const w = plain(q), first = w.split(' ').map((x) => BYWORD[x]).find(Boolean), open = /\bopen\b/.test(w); if (!first) return null;
  const n = +(w.match(/(\d+)/)?.[1] || 0), nearWord = w.match(/\b(?:of|from|near|to|by)\b (?:a |an |the |my )?(.+?)(?: open.*| now.*)?$/)?.[1]; let l = places.of(first), said = [first === 'coffee' ? 'cafes' : WORDS[first].split(' ')[1] || WORDS[first].split(' ')[0]];
  if (open) { l = l.filter((a) => openAt(a, hour)); said.push('open now'); }
  if (nearWord && nearWord !== 'me' && nearWord !== 'here') {
    const nw = nearWord.replace(/ stations?| stops?/, '').split(' '), g = nw.length === 1 ? BYWORD[nw[0]] : null, min = n || 5, metres = /\bk?m\b|metre|meter/.test(w) && !/min/.test(w), max = metres ? n * (/km/.test(w) ? 1000 : 1) : min * 78 * 0.8;
    const to = g ? places.of(g) : [places.find(nearWord, me, 1)[0]].filter(Boolean); if (to.length) { l = l.map((a) => { let b = 1e9, t; for (const x of to) { const d = dist(a.p, x.p); if (d < b) { b = d; t = x; } } return { ...a, by: b, to: t }; }).filter((a) => a.by <= max); said.push(metres ? `within ${n} ${/km/.test(w) ? 'km' : 'm'}` : `within ${min} min walk`, 'of ' + (g ? 'a ' + (g === 'metro' ? 'metro station' : WORDS[g].split(' ')[0]) : to[0].n)); }
  }
  return { items: l.map((a) => ({ ...a, d: dist(a.p, me) })).sort((a, b) => a.d - b.d).slice(0, 60), said: said.join(' '), g: first };
}

const AREAS = [['New Delhi', 77.2090, 28.6139, 'नई दिल्ली'], ['Connaught Place', 77.2197, 28.6322, 'कनॉट प्लेस'], ['Paharganj', 77.2126, 28.6447, 'पहाड़गंज'], ['Daryaganj', 77.2402, 28.6437, 'दरियागंज'], ['Chanakyapuri', 77.1862, 28.5936, 'चाणक्यपुरी'], ['Nizamuddin', 77.2466, 28.5905, 'निज़ामुद्दीन'], ['Golf Links', 77.2322, 28.5985, ''], ['Karol Bagh', 77.1901, 28.6514, 'करोल बाग़'], ['Lodhi Colony', 77.2226, 28.5846, 'लोधी कॉलोनी'], ['Jor Bagh', 77.2189, 28.5882, 'जोर बाग़'], ['Pandara Park', 77.2316, 28.6068, ''], ['Old Delhi', 77.2309, 28.6562, 'पुरानी दिल्ली']].map(([n, x, y, h]) => [n, 'neighbourhood', x, y, h]);

// Metro: the part of the Delhi network inside this map.
const M = { 'Karol Bagh': [77.1885, 28.644], Jhandewalan: [77.1999, 28.6443], 'RK Ashram Marg': [77.2083, 28.6392], 'Rajiv Chowk': [77.21931, 28.63271], 'Barakhamba Road': [77.2249, 28.6298], 'Mandi House': [77.2342, 28.6259], 'Supreme Court': [77.2425, 28.6234], Indraprastha: [77.24955, 28.6206], 'Kashmere Gate': [77.22805, 28.66667], 'Chandni Chowk': [77.2302, 28.6583], 'Chawri Bazar': [77.2263, 28.6494], 'New Delhi': [77.22175, 28.6425], 'Patel Chowk': [77.21449, 28.62337], 'Central Secretariat': [77.2118, 28.6152], 'Udyog Bhawan': [77.2119, 28.6113], 'Lok Kalyan Marg': [77.2111, 28.59735], 'Jor Bagh': [77.21253, 28.58651], 'Lal Quila': [77.2366, 28.6567], 'Jama Masjid': [77.2375, 28.6503], 'Delhi Gate': [77.2404, 28.6401], ITO: [77.2406, 28.6284], Janpath: [77.2196, 28.6259], 'Khan Market': [77.2285, 28.6027], 'JLN Stadium': [77.2334, 28.5906], Jangpura: [77.23932, 28.58304], 'Lajpat Nagar': [77.24404, 28.57928] };
const LINES = { Yellow: ['#E8B900', ['Kashmere Gate', 'Chandni Chowk', 'Chawri Bazar', 'New Delhi', 'Rajiv Chowk', 'Patel Chowk', 'Central Secretariat', 'Udyog Bhawan', 'Lok Kalyan Marg', 'Jor Bagh']], Blue: ['#2F6FED', ['Karol Bagh', 'Jhandewalan', 'RK Ashram Marg', 'Rajiv Chowk', 'Barakhamba Road', 'Mandi House', 'Supreme Court', 'Indraprastha']], Violet: ['#8A5BC8', ['Kashmere Gate', 'Lal Quila', 'Jama Masjid', 'Delhi Gate', 'ITO', 'Mandi House', 'Janpath', 'Central Secretariat', 'Khan Market', 'JLN Stadium', 'Jangpura', 'Lajpat Nagar']] };
function metro(from, to, streets) {
  const near = (p) => Object.entries(M).map(([n, q]) => [n, dist(p, q)]).sort((a, b) => a[1] - b[1]).slice(0, 3); let best = null;
  for (const [a, da] of near(from)) for (const [b, db] of near(to)) {
    if (a === b) continue; const g = new Map(), via = new Map(), q = new Heap(); for (const [L, [, s]] of Object.entries(LINES)) if (s.includes(a)) { g.set(a + L, 0); q.push(0, [a, L]); }
    while (q.size) { const [n, L] = q.pop(), d = q.top; if (d > g.get(n + L)) continue; if (n === b) { const t = d + (da + db) * 1.3 / 80 + 4; if (!best || t < best.t) { const legs = []; let k = n + L; while (via.has(k)) { const v = via.get(k); if (v.L === v.to[1]) legs.unshift([v.n, v.to[0], v.L]); k = v.n + v.L; } best = { t, a, b, legs }; } break; } const s = LINES[L][1], i = s.indexOf(n); for (const m of [s[i - 1], s[i + 1]]) if (m && d + 2.1 < (g.get(m + L) ?? 1e9)) { g.set(m + L, d + 2.1); via.set(m + L, { n, L, to: [m, L] }); q.push(d + 2.1, [m, L]); } for (const [L2, [, s2]] of Object.entries(LINES)) if (L2 !== L && s2.includes(n) && d + 4.5 < (g.get(n + L2) ?? 1e9)) { g.set(n + L2, d + 4.5); via.set(n + L2, { n, L, to: [n, L2] }); q.push(d + 4.5, [n, L2]); } }
  }
  if (!best || !best.legs.length) return null; const rides = []; for (const [a, b, L] of best.legs) { const l = rides[rides.length - 1]; l && l.L === L ? (l.to = b, l.n++, l.line.push(M[b])) : rides.push({ L, from: a, to: b, n: 1, line: [M[a], M[b]] }); }
  const w1 = streets.route(from, M[best.a], { mode: 'walk' }), w2 = streets.route(M[best.b], to, { mode: 'walk' }); if (!w1 || !w2) return null;
  const stops = rides.reduce((s, r) => s + r.n, 0); return { mode: 'metro', w1, w2, rides, min: w1.min + w2.min + stops * 2.1 + (rides.length - 1) * 4.5 + 3, len: w1.len + w2.len + rides.reduce((s, r) => s + lineLength(r.line), 0), up: 0, turns: [], line: [...w1.line, ...rides.flatMap((r) => r.line), ...w2.line], fare: stops < 3 ? 11 : stops < 6 ? 21 : 32, walk: w1.min + w2.min };
}

// Sun and moon, for any place and time (UTC day and minutes of local time in India).
function sunAt(p, date, hour, zone = 5.5) { const d = Math.floor(date / 864e5) - 10957.5 + (hour - zone) / 24, g = (357.529 + 0.98560028 * d) * R, q = 280.459 + 0.98564736 * d, L = (q + 1.915 * Math.sin(g) + 0.02 * Math.sin(2 * g)) * R, e = 23.44 * R, dec = Math.asin(Math.sin(e) * Math.sin(L)), ra = Math.atan2(Math.cos(e) * Math.sin(L), Math.cos(L)), st = (280.46061837 + 360.98564736629 * d + p[0]) * R, H = st - ra, la = p[1] * R; return { alt: Math.asin(Math.sin(la) * Math.sin(dec) + Math.cos(la) * Math.cos(dec) * Math.cos(H)) / R, az: (Math.atan2(-Math.sin(H), Math.tan(dec) * Math.cos(la) - Math.sin(la) * Math.cos(H)) / R + 360) % 360 }; }
function sunTimes(p, date, zone = 5.5) { let up = null, down = null, last = -1; for (let m = 0; m < 1440; m += 1) { const a = sunAt(p, date, m / 60, zone).alt + 0.833; if (m && last < 0 && a >= 0) up = m / 60; if (m && last >= 0 && a < 0) down = m / 60; last = a; } return { up, down }; }
const moonAge = (date) => ((date / 864e5 - 10962.76) % 29.530588 + 29.530588) % 29.530588;

// Codes for a point
const DG = ['FC98', 'J327', 'K456', 'LMPT'];
function digipin([x, y]) { let a = 2.5, b = 38.5, c = 63.5, d = 99.5, o = ''; if (y < a || y > b || x < c || x > d) return null; for (let i = 1; i <= 10; i++) { const h = (b - a) / 4, w = (d - c) / 4, r = Math.min(3, Math.max(0, 3 - Math.floor((y - a) / h))), k = Math.min(3, Math.max(0, Math.floor((x - c) / w))); o += DG[r][k]; if (i === 3 || i === 6) o += '-'; b = a + h * (4 - r); a = a + h * (3 - r); c = c + w * k; d = c + w; } return o; }
function pluscode([x, y]) { const A = '23456789CFGHJMPQRVWX'; let la = y + 90, lo = x + 180, o = '', s = 20; for (let i = 0; i < 5; i++) { const a = Math.floor(la / s), b = Math.floor(lo / s); o += A[a] + A[b]; la -= a * s; lo -= b * s; s /= 20; if (i === 3) o += '+'; } return o; }
function geohash([x, y], n = 9) { const A = '0123456789bcdefghjkmnpqrstuvwxyz'; let a = [-90, 90], b = [-180, 180], o = '', e = true, v = 0, k = 0; while (o.length < n) { const t = e ? b : a, m = (t[0] + t[1]) / 2, z = e ? x : y; v = v * 2 + (z >= m ? 1 : 0); t[z >= m ? 0 : 1] = m; e = !e; if (++k === 5) { o += A[v]; v = k = 0; } } return o; }
function utm([lo, la]) { const z = Math.floor((lo + 180) / 6) + 1, a = 6378137, f = 1 / 298.257223563, e = f * (2 - f), ep = e / (1 - e), p = la * R, l = (lo - (z * 6 - 183)) * R, N = a / Math.sqrt(1 - e * Math.sin(p) ** 2), T = Math.tan(p) ** 2, C = ep * Math.cos(p) ** 2, A = l * Math.cos(p), m = a * ((1 - e / 4 - 3 * e * e / 64) * p - (3 * e / 8 + 3 * e * e / 32) * Math.sin(2 * p) + (15 * e * e / 256) * Math.sin(4 * p)); return `${z}${'CDEFGHJKLMNPQRSTUVWX'[Math.floor((la + 80) / 8)]} ${Math.round(0.9996 * N * (A + (1 - T + C) * A ** 3 / 6) + 5e5)} ${Math.round(0.9996 * (m + N * Math.tan(p) * (A * A / 2 + (5 - T + 9 * C) * A ** 4 / 24)) + (la < 0 ? 1e7 : 0))}`; }
const dms = ([x, y]) => [[y, 'N', 'S'], [x, 'E', 'W']].map(([v, a, b]) => { const q = Math.abs(v), d = Math.floor(q), m = Math.floor((q - d) * 60); return `${d}° ${m}′ ${((q - d) * 3600 - m * 60).toFixed(1)}″ ${v < 0 ? b : a}`; }).join(', ');
const ME = [77.21795, 28.63165];
if (typeof module !== 'undefined') module.exports = { Streets, Places, understand, metro, sunAt, sunTimes, digipin, pluscode, geohash, utm, dms, dist, ME, M, LINES, AREAS, smartFind, along, moonAge, areaOf };
