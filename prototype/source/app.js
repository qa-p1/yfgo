// yfgo prototype. S is what the app knows, draw() writes the panel for it, the map stays alive under it.
const $ = (s, e = document) => e.querySelector(s), $$ = (s, e = document) => [...e.querySelectorAll(s)];
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => '&#' + c.charCodeAt() + ';');
const I = (n, f, st = '') => `<span class="i ${f ? 'f' : ''}" style="${st}" aria-hidden="true">&#x${ICONS[n]};</span>`;
const DAY = Date.UTC(2026, 11, 24), NOW = 16.67; // the prototype's clock: Thursday, 16:40 in Delhi
let map, map2, ST, PL, T = {}, sim = null, meM, marks = [], undo = null, toastT = 0, hist = [];
const START = {
  r: 'map', arg: '', h: 'peek', as: innerWidth > 900 ? 'pc' : 'phone', c: 'Sky', icon: 'A', look: 'Calm', three: 1, words: 1, names: 'English', layers: { metro: 0, cycle: 0, rain: 0, air: 0, names: 0 }, hide: [], sheet: '', cover: '', tool: '',
  q: '', cat: '', to: null, mode: 'walk', wish: 'fast', stops: [], avoid: { tolls: 1, unpaved: 1, uturn: 0, motorway: 0, ferry: 0, tunnel: 0 }, when: 'now', sel: 0, voice: 'Everything', me: ME, hd: 200, follow: 0,
  saved: ["Wenger's", 'Lodhi Gardens', 'Agrasen ki Baoli', 'Indian Coffee House'], been: ['India Gate', 'Jantar Mantar Astronomical Observatory, Delhi'], pins: ['Khan Market'], recent: ["Humayun's Tomb", 'atm', 'Red Fort'], tried: [], seenTips: [],
  regions: [['Delhi', 32, '24 Dec', 1], ['Punjab', 146, '24 Dec', 1]], packs: { Map: 1, Routes: 1, Search: 1, Heights: 1, Satellite: 0, Stories: 1 }, only: 0, wifi: 1, auto: 1, day: 0, dd: 3, lock: 1, net: { map: 1, weather: 1, transit: 1, wiki: 1, reviews: 0 }, car: 'Hatchback', live: 0, note: {}, units: 'Kilometres', filt: [], list: 'All',
};
let S = structuredClone(START); try { const o = JSON.parse(localStorage.getItem('yfgo-sky')); if (o?.packs) for (const k of ['c', 'icon', 'look', 'saved', 'been', 'tried', 'seenTips', 'regions', 'note', 'names', 'words', 'three', 'packs']) if (o[k] !== undefined) S[k] = o[k]; } catch {}

const km = (m) => S.units === 'Miles' ? (m / 1609 < 0.2 ? Math.round(m * 3.281 / 10) * 10 + ' ft' : (m / 1609).toFixed(1) + ' mi') : S.units === 'Steps' && m < 6000 ? Math.round(m / 0.72 / 10) * 10 + ' steps' : m < 1000 ? Math.round(m / 10) * 10 + ' m' : (m / 1000).toFixed(m < 1e4 ? 1 : 0) + ' km';
const mins = (m) => m < 60 ? Math.max(1, Math.round(m)) + ' min' : Math.floor(m / 60) + ' h ' + Math.round(m % 60) + ' min';
const mb = (m) => m < 1 ? Math.max(1, Math.round(m * 1000)) + ' KB' : m < 1000 ? (m < 10 ? m.toFixed(1) : Math.round(m)) + ' MB' : (m / 1000).toFixed(1) + ' GB';
const KIND = { attraction: 'Sight', station: 'Metro station', fast_food: 'Quick food', place_of_worship: 'Place of worship', archaeological_site: 'Old site', atm: 'Cash machine', drinking_water: 'Drinking water', marketplace: 'Market', subway_entrance: 'Metro gate' };
const SRCK = { coffee: 'Cafe', food: 'Restaurant', cash: 'Bank', medicine: 'Pharmacy', doctor: 'Doctor', stay: 'Hotel', gym: 'Gym', salon: 'Salon', drink: 'Bar', market: 'Market', worship: 'Place of worship', fuel: 'Fuel', charge: 'Charger' };
const kind = (a) => a.src && SRCK[a.k] || KIND[a.k] || (a.k[0].toUpperCase() + a.k.slice(1)).replace(/_/g, ' ');
const look = (g) => LOOKS_LIKE[g] || LOOKS_LIKE.other, gi = (g) => `<span class="ic k" style="--k:${look(g)[1]}">${I(look(g)[0], 1)}</span>`;
const isOpen = (a, h = NOW) => { const x = hoursOf(a); if (!x) return ''; const o = openAt(a, h); return x[0] === 0 && x[1] === 24 ? '<span class="good">Open all day</span>' : o ? x[1] - h < 0.75 ? `<span class="bad">Closes in ${Math.round((x[1] - h) * 60)} min</span>` : `<span class="good">Open</span> until ${clock(x[1])}` : `<span class="bad">Closed</span>, opens ${clock(x[0])}`; };
const accent = () => getComputedStyle($('#app')).getPropertyValue('--accent').trim() || '#0B79B5';
const darkNow = () => S.car2 || document.documentElement.dataset.theme === 'dark' || (document.documentElement.dataset.theme !== 'light' && matchMedia('(prefers-color-scheme:dark)').matches);
const probe = document.createElement('span'); // the real accent, also when it comes from light-dark()
const ac = () => { probe.style.cssText = 'color:var(--accent);display:none'; $('#app').append(probe); const c = getComputedStyle(probe).color; probe.remove(); return c; };

// parts
const li = (a, ic, t, d, end) => `<button class="sr" data-a="${esc(a)}">${ic[0] === '<' ? ic : `<span class="ic">${I(ic)}</span>`}<span class="col g"><span class="s two">${t}</span>${d ? `<span class="c two">${d}</span>` : ''}</span>${end ?? I('caretRight', 0, 'font-size:17px;color:var(--faint)')}</button>`;
const sw = (a, on, t, d, ic) => `<button class="sr" role="switch" aria-checked="${!!on}" data-a="${a}">${ic ? `<span class="ic">${I(ic)}</span>` : ''}<span class="col g"><span class="s">${t}</span>${d ? `<span class="c">${d}</span>` : ''}</span><span class="sw"></span></button>`;
const bar = (t, end = '') => `<div class="top"><button class="ib" data-a="back" aria-label="Back">${I('arrowLeft')}</button><h1 class="t clip">${t}</h1><span class="g"></span>${end}</div>`;
const seg = (a, cur, l) => `<div class="seg">${l.map((k) => { const [v, t] = Array.isArray(k) ? k : [k, k]; return `<button data-a="${a}:${v}" aria-pressed="${String(cur) === String(v)}">${t}</button>`; }).join('')}</div>`;
const chips = (a, cur, l) => `<div class="chips">${l.map((k) => { const [v, t, ic] = Array.isArray(k) ? k : [k, k]; return `<button class="chip" data-a="${a}:${v}" aria-pressed="${Array.isArray(cur) ? cur.includes(v) : cur === v}">${ic ? I(ic) : ''}${t}</button>`; }).join('')}</div>`;
const card = (h, x = '') => `<section class="card list" ${x}>${h}</section>`;
const hd = (t, e = '') => `<div class="row" style="margin-top:4px"><h2 class="t">${t}</h2><span class="g"></span>${e}</div>`;
const btn = (a, ic, t, c = '') => `<button class="btn ${c}" data-a="${esc(a)}">${ic ? I(ic) : ''}${t}</button>`;
const range = (r, min, max, v, step = 1, l = '') => `<input class="rg" type="range" data-r="${r}" min="${min}" max="${max}" step="${step}" value="${v}" aria-label="${l || r}">`;
const line2 = (l) => l.map(([ic, t, d]) => `<div class="sr"><span class="ic">${I(ic)}</span><span class="col g"><span class="s">${t}</span>${d ? `<span class="c">${d}</span>` : ''}</span></div>`).join('');
const plRow = (a, x, act) => li(act || 'place:' + a.n + '@' + a.i, gi(a.g), esc(a.n), `${kind(a)}${a.d !== undefined ? ', ' + km(a.d) : ''}${isOpen(a) ? ', ' + isOpen(a) : ''}${x ? '<br>' + x : ''}`);
const spark = (v, c = 'var(--accent)', hgt = 62) => { const lo = Math.min(...v), hi = Math.max(...v, lo + 6), p = v.map((y, i) => `${(i / (v.length - 1) * 320).toFixed(1)},${(hgt - 6 - (y - lo) / (hi - lo) * (hgt - 14)).toFixed(1)}`).join(' '); return `<svg viewBox="0 0 320 ${hgt}" preserveAspectRatio="none" style="width:100%;height:${hgt}px;display:block" aria-hidden="true"><polygon points="0,${hgt} ${p} 320,${hgt}" fill="${c}" opacity=".16"/><polyline points="${p}" fill="none" stroke="${c}" stroke-width="2.5" vector-effect="non-scaling-stroke" stroke-linejoin="round"/></svg>`; };
const sample = (t) => `<p class="sam">${t}</p>`;

function say(t, act) { undo = act?.[1] || null; const e = $('#toast'); e.innerHTML = `<span>${t}</span>${act ? `<button data-a="undo">${act[0]}</button>` : ''}`; e.classList.add('on'); clearTimeout(toastT); toastT = setTimeout(() => e.classList.remove('on'), act ? 6000 : 3400); }
function talk(t) { if (S.voice === 'Nothing') return; try { speechSynthesis.cancel(); const u = new SpeechSynthesisUtterance(t); u.rate = 1.03; speechSynthesis.speak(u); } catch {} }

// marks on the map
function mark(p, html, o = {}) { const e = document.createElement('div'); e.innerHTML = html; const m = new maplibregl.Marker({ element: e, anchor: o.anchor || 'center', draggable: !!o.drag }).setLngLat(p).addTo(map); if (o.drag) m.on('dragend', () => { const l = m.getLngLat(); o.drag([l.lng, l.lat]); }); if (o.a) e.dataset.a = o.a; marks.push(m); return m; }
const pin = (p, ic, c, o = {}) => mark(p, `<div class="pinbox"><div class="pin" ${c ? `style="--pc:${c}"` : ''}>${ICONS[ic] ? I(ic, 1, 'font-size:18px') : `<span>${ic}</span>`}</div></div>`, { anchor: 'bottom', ...o });
const clearMarks = () => { marks.forEach((m) => m.remove()); marks = []; };
const pad = () => S.as === 'pc' ? { top: 60, bottom: 60, left: 60, right: 80 } : { top: S.r === 'drive' ? 130 : 70, bottom: Math.min(panelH() + 34, $('#app').clientHeight - 230), left: 36, right: 62 };
const panelH = () => S.as === 'pc' ? 0 : $('#panel').offsetHeight && +$('#app').style.getPropertyValue('--ph').replace('px', '') || 140;
function fit(l, o = {}) { if (!l?.length) return; const b = new maplibregl.LngLatBounds(l[0], l[0]); l.forEach((p) => b.extend(p)); map.fitBounds(b, { padding: pad(), pitch: 0, bearing: 0, maxZoom: 16.5, duration: 900, ...o }); }
function fly(p, z = 16, o = {}) { const b = S.as === 'pc' ? 0 : -(panelH() / 2) + 20; map.easeTo({ center: p, zoom: z, offset: [0, b], duration: 1000, ...o }); }
const styleOpts = () => ({ accent: ac(), three: S.three, words: S.words, names: S.names, layers: S.layers, hide: S.hide });
const lookNow = () => S.look === 'Calm' && darkNow() ? 'Night' : S.look;
const restyle = () => { map?.setStyle(mapStyle(lookNow(), styleOpts()), { diff: false }); };

// moving about
/** The three places the sheet rests. The low one ends after a whole row, so nothing is ever cut in half. */
function heights() {
  const H = $('#app').clientHeight, nav = rootPage() ? $('#nav').offsetHeight : 0, pg = $('#page'), top = pg.getBoundingClientRect().top - $('#panel').getBoundingClientRect().top; let low = 0;
  for (const c of pg.children) { const b = c.offsetTop + c.offsetHeight - pg.offsetTop; if (low && b > (S.r === 'drive' ? 80 : 172)) break; low = b; if (S.r === 'drive') break; }
  const full = H - 62, peek = Math.min(top + Math.min(low, 260) + 14 + nav, H * 0.42); return { peek, half: Math.min(full, Math.max(Math.round(H * 0.5), peek + 60)), full };
}
const rootPage = () => ['map', 'around', 'saved', 'trips', 'you'].includes(S.r);
function setPanel(h) { S.h = h; const v = heights()[h] || heights().half; const a = $('#app'); a.style.setProperty('--full', heights().full + 'px'); a.style.setProperty('--navh', (rootPage() ? $('#nav').offsetHeight : 0) + 'px'); a.style.setProperty('--ph', v + 'px'); $('#panel').classList.toggle('peek', h === 'peek'); $('#panel').classList.toggle('full', h === 'full'); if (h !== 'full' && S.as !== 'pc') $('#page').scrollTop = 0; }
function leave() { if (sim) { cancelAnimationFrame(sim.id); sim = null; } if (S.tool) { TOOLS[S.tool].end?.(); S.tool = ''; T = {}; } $('#app').classList.remove('cmp', 'inking'); $('#cover').innerHTML = ''; S.cover = ''; clearMarks(); wipe(); S.live = 0; if (S.car2) { S.car2 = 0; restyle(); } meM?.getElement().firstChild.classList.remove('go'); meM?.setLngLat(S.me); try { speechSynthesis.cancel(); } catch {} }
let searchAt = null;
function go(r, arg = '', h) { if (r !== 'search') { S.moved = 0; S.box = 0; } if (!(S.r === r && String(S.arg) === String(arg))) hist.push([S.r, S.arg, S.h, S.tool]); if (hist.length > 40) hist.shift(); leave(); S.r = r; S.arg = arg; S.sheet = ''; draw(); $('#page').scrollTop = 0; setPanel(h || (r === 'map' ? 'peek' : ['features', 'looks', 'you', 'offline', 'diary', 'search'].includes(r) ? 'full' : 'half')); ENTER[r]?.(arg); }
const ENTER = {};

function draw() {
  const root = document.documentElement, wide = innerWidth > 900, app = $('#app'); if (!wide) S.as = 'phone';
  document.body.className = [wide ? 'wide' : '', 'as' + S.as, S.car2 ? 'car' : ''].join(' '); app.classList.toggle('pc', S.as === 'pc'); app.classList.toggle('phone', S.as !== 'pc'); app.dataset.c = S.c;
  $$('#bar [data-a^=as]').forEach((b) => b.setAttribute('aria-pressed', b.dataset.a === 'as:' + S.as));
  const nav = [['map', 'mapTrifold'], ['around', 'compass'], ['saved', 'bookmarkSimple'], ['trips', 'suitcaseRolling'], ['you', 'user']], names = { map: 'Map', around: 'Around me', saved: 'Saved places', trips: 'Trips', you: 'You and settings' };
  const nh = nav.map(([k, ic]) => `<button data-a="go:${k}" aria-label="${names[k]}" title="${names[k]}" ${S.r === k ? 'aria-current="page"' : ''}>${I(ic, S.r === k)}</button>`).join(''); $('#nav').innerHTML = nh; $('#nav').style.display = rootPage() ? '' : 'none'; $('#rail').innerHTML = `<div class="logo" style="margin-bottom:10px;font-size:22px">yfgo</div>${nh}<span class="g"></span><button data-a="go:tools" title="All tools" aria-label="All tools">${I('squaresFour')}</button><button data-a="go:offline" title="Offline maps" aria-label="Offline maps">${I('downloadSimple')}</button>`;
  const pg = $('#page'), y = pg.scrollTop, f = document.activeElement, fi = f?.matches?.('#page input') && f.id, at = fi && f.selectionStart; pg.innerHTML = S.tool ? toolPage() : PAGES[S.r](S.arg); pg.scrollTop = y; if (S.h === 'peek' && S.as !== 'pc') setPanel('peek'); if (fi && $('#' + fi)) { const n = $('#' + fi); n.focus({ preventScroll: true }); try { n.setSelectionRange(at, at); } catch {} } $('#float').innerHTML = floats();
  let sc = $('#scrim'); if (S.sheet) { const [k, ...x] = S.sheet.split(':'), h = SHEETS[k](x.join(':')); if (!sc) { sc = document.createElement('div'); sc.id = 'scrim'; app.append(sc); sc.innerHTML = `<div class="sheet" role="dialog" aria-modal="true">${h}</div>`; } else { const y2 = $('.sheet').scrollTop; $('.sheet').innerHTML = h; $('.sheet').scrollTop = sc.dataset.k === k ? y2 : 0; } sc.dataset.k = k; } else sc?.remove();
  $('#cover').innerHTML = S.cover ? COVERS[S.cover]() : '';
  try { localStorage.setItem('yfgo-sky', JSON.stringify(S)); } catch {}
}
function floats() {
  if (S.r === 'drive') return driveHud();
  if (S.h === 'full' && S.as !== 'pc') return '';
  const col = `<div class="tr"><button class="rb" data-a="sheet:looks" aria-label="How the map looks">${I('stack')}</button><button class="rb" data-a="north" aria-label="Turn north up, or tilt the map">${I('compass', 0, `transform:rotate(${-(map?.getBearing() || 0)}deg)`)}</button></div>`;
  const pills = S.r === 'search' && S.moved ? `<button class="fp" data-a="area" style="color:var(--at)">${I('magnifyingGlass')}Search this area</button>` : S.tool ? TOOLS[S.tool].float?.() || '' : rootPage() ? `<button class="fp" data-a="sheet:weather">${I('sun')}21°<span style="color:var(--soft)">Air 164</span></button>${S.tip ? '' : ''}` : '';
  return `<div class="tl">${pills}</div>${col}<div class="br"><div class="stackb pconly"><button class="rb" data-a="zoom:1" aria-label="Closer">${I('plus')}</button><button class="rb" data-a="zoom:-1" aria-label="Further away">${I('minus')}</button></div><button class="rb" data-a="follow" aria-pressed="${!!S.follow}" aria-label="Show where I am">${I('gpsFix', S.follow)}</button></div>`;
}
const PAGES = {}, SHEETS = {}, COVERS = {}, TOOLS = {};
const toolPage = () => { const t = TOOLS[S.tool]; return bar(t.t) + t.html(); };

/** Runs what a feature opens. */
function run(x) { const i = x.indexOf(':'), k = i < 0 ? x : x.slice(0, i), v = i < 0 ? '' : x.slice(i + 1); (A[k] || (() => {}))(v); draw(); }
function tried(x) { for (const g of FEATURES) for (const f of g[3]) if (f[4] === x && !S.tried.includes(f[0])) S.tried.push(f[0]); }
