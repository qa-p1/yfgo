// How the map looks. One builder makes every look from a short list of colours.
const LOOKS = {
  Calm: { land: '#EDEFF1', green: '#D3E8D0', water: '#B9D9EE', build: '#E1E4E8', road: '#FFFFFF', edge: '#D9DEE4', big: '#FFE9B8', bigEdge: '#EFCB84', path: '#C3B7A4', rail: '#B8BEC7', text: '#38424E', halo: '#F7F8F9', park: '#3C7A46', wtext: '#3F7FA8', top: '#ECEEF1' },
  Bright: { land: '#F6F3E8', green: '#B9E3A8', water: '#86CDF4', build: '#EBDCC8', road: '#FFFFFF', edge: '#E0D3BE', big: '#FFD257', bigEdge: '#E8A72B', path: '#D98E5F', rail: '#8E99A8', text: '#22303C', halo: '#FFFFFF', park: '#2A7A34', wtext: '#0F6CA3', top: '#F5E9DA' },
  Night: { land: '#171C24', green: '#1B2C27', water: '#0F2A3E', build: '#222934', road: '#343E4C', edge: '#12161D', big: '#56637A', bigEdge: '#1A202A', path: '#4D5662', rail: '#3E4858', text: '#C9D3DF', halo: '#11151B', park: '#7DB089', wtext: '#6FA9CE', top: '#2D3644', dark: 1 },
  Satellite: { sat: 1, land: '#26302A', green: '#26302A', water: '#1B3444', build: '#5B625C', road: 'rgba(255,255,255,.5)', edge: 'rgba(0,0,0,.25)', big: 'rgba(255,221,140,.75)', bigEdge: 'rgba(0,0,0,.3)', path: 'rgba(255,255,255,.4)', rail: 'rgba(255,255,255,.4)', text: '#FFFFFF', halo: '#1B231E', park: '#D6FFCF', wtext: '#CBEBFF', top: '#8A8F86', dark: 1 },
  Paper: { land: '#F1E7D3', green: '#CFD9AE', water: '#A9C7C4', build: '#DFC9A6', road: '#FBF6EA', edge: '#B79F78', big: '#E7A871', bigEdge: '#A9683A', path: '#A98A5C', rail: '#8B7656', text: '#4A3A24', halo: '#F6EFDF', park: '#5C7031', wtext: '#3C6B6A', top: '#EAD9BC' },
  Ink: { land: '#FFFFFF', green: '#F1F1F1', water: '#111111', build: '#E4E4E4', road: '#111111', edge: '#FFFFFF', big: '#111111', bigEdge: '#FFFFFF', path: '#9A9A9A', rail: '#9A9A9A', text: '#111111', halo: '#FFFFFF', park: '#444444', wtext: '#FFFFFF', top: '#FFFFFF' },
  Metro: { land: '#F4F5F7', green: '#E8F0E7', water: '#DCE9F2', build: '#ECEEF1', road: '#FFFFFF', edge: '#ECEEF1', big: '#FFFFFF', bigEdge: '#DDE1E7', path: '#E4E4E4', rail: '#C9CED6', text: '#6B7683', halo: '#F9FAFB', park: '#7B9A80', wtext: '#7FA5BF', top: '#F2F3F5' },
  'High contrast': { land: '#FFFFFF', green: '#BFE8BF', water: '#7CC4FF', build: '#D5D5D5', road: '#FFFFFF', edge: '#000000', big: '#FFD000', bigEdge: '#000000', path: '#7A3E00', rail: '#000000', text: '#000000', halo: '#FFFFFF', park: '#004D12', wtext: '#003A70', top: '#EDEDED' },
};
const none = () => ({ type: 'FeatureCollection', features: [] });
const OV = Object.fromEntries('area reach shade fog alts route lines dots metro rain planes pl house'.split(' ').map((k) => [k, none()]));
const F = (geometry, properties = {}) => ({ type: 'Feature', properties, geometry });
const fc = (features) => ({ type: 'FeatureCollection', features });
const ln = (c, p) => F({ type: 'LineString', coordinates: c }, p), pt = (c, p) => F({ type: 'Point', coordinates: c }, p), pg = (r, p) => F({ type: 'Polygon', coordinates: [r[0] === r[r.length - 1] ? r : [...r, r[0]]] }, p);
const ring = (p, m, n = 40) => [...Array(n + 1)].map((_, i) => move(p, i * 360 / n, m));
/** Puts something on the map and remembers it, so it is still there after the look changes. */
const put = (id, d) => { OV[id] = d; try { map?.getSource(id)?.setData(d); } catch {} };
const wipe = (...l) => (l.length ? l : ['area', 'reach', 'shade', 'fog', 'alts', 'route', 'lines', 'dots', 'rain', 'planes']).forEach((k) => put(k, none()));

const byZoom = (...a) => ['interpolate', ['exponential', 1.6], ['zoom'], ...a];
const isKind = (...k) => ['in', ['coalesce', ['get', 'kind_detail'], ['get', 'kind']], ['literal', k]];
const BIG = isKind('motorway', 'motorway_link', 'trunk', 'trunk_link', 'primary', 'primary_link'), MIDR = isKind('secondary', 'secondary_link', 'tertiary', 'tertiary_link'), SMALLR = isKind('unclassified', 'residential', 'living_street', 'service', 'alley', 'busway'), PATHS = isKind('footway', 'path', 'pedestrian', 'steps', 'cycleway', 'track', 'sidewalk', 'crossing', 'corridor');

function mapStyle(name, o = {}) {
  const c = LOOKS[name], ac = o.accent || '#E8402A', big = o.words || 1, font = ['Bricolage Grotesque'], metroOn = o.layers.metro || name === 'Metro', nm = o.names === 'Both' ? ['case', ['all', ['has', 'name:hi'], ['has', 'name']], ['concat', ['coalesce', ['get', 'name:en'], ['get', 'name']], '\n', ['get', 'name:hi']], ['coalesce', ['get', 'name:en'], ['get', 'name']]] : o.names === 'Local' ? ['coalesce', ['get', 'name:hi'], ['get', 'name']] : ['case', ['in', 'ا', ['to-string', ['get', 'name:en']]], ['get', 'name'], ['coalesce', ['get', 'name:en'], ['get', 'name']]];
  const V = (id, type, sl, paint, x = {}) => ({ id, type, source: 'm', 'source-layer': sl, paint, ...x }), round = { layout: { 'line-cap': 'round', 'line-join': 'round' } };
  const road = (id, f, w, col, edge, min) => [V(id + '-e', 'line', 'roads', { 'line-color': edge, 'line-width': byZoom(...w.map((v, i) => i % 2 ? v + (v > 3 ? 2 : 1) : v)) }, { filter: f, minzoom: min, ...round }), V(id, 'line', 'roads', { 'line-color': col, 'line-width': byZoom(...w) }, { filter: f, minzoom: min, ...round })];
  const text = (color, halo = 1.6) => ({ 'text-color': color, 'text-halo-color': c.halo, 'text-halo-width': halo, 'text-halo-blur': 0.4 });
  return {
    version: 8, light: { anchor: 'map', position: [1.3, 210, 40], intensity: c.dark ? 0.15 : 0.32, color: '#ffffff' },
    sky: { 'sky-color': c.dark ? '#0E1622' : '#A9D3F5', 'horizon-color': c.dark ? '#26354A' : '#E9F3FA', 'fog-color': c.dark ? '#171C24' : '#EEF2F5', 'sky-horizon-blend': 0.7, 'horizon-fog-blend': 0.6, 'fog-ground-blend': 0.8, 'atmosphere-blend': 0 },
    sources: {
      m: { type: 'vector', tiles: ['yf://{z}/{x}/{y}'], minzoom: 0, maxzoom: 15, attribution: '© OpenStreetMap' },
      ...(c.sat ? { s: { type: 'image', url: 'data/sat.jpg', coordinates: [[77.14599609375, 28.671310915880838], [77.27783203125, 28.671310915880838], [77.27783203125, 28.574874047446972], [77.14599609375, 28.574874047446972]] } } : {}),
      ...Object.fromEntries(Object.entries(OV).map(([k, d]) => [k, { type: 'geojson', data: d, lineMetrics: k === 'route', tolerance: 0.2 }])),
    },
    layers: [
      { id: 'bg', type: 'background', paint: { 'background-color': c.water } },
      V('earth', 'fill', 'earth', { 'fill-color': c.land }),
      V('use', 'fill', 'landuse', { 'fill-color': c.green, 'fill-opacity': 0.95 }, { filter: isKind('park', 'garden', 'nature_reserve', 'forest', 'wood', 'grass', 'grassland', 'golf_course', 'recreation_ground', 'cemetery', 'village_green', 'meadow', 'scrub', 'pitch', 'playground', 'protected_area', 'national_park', 'farmland', 'orchard') }),
      V('water', 'fill', 'water', { 'fill-color': c.water }, { filter: ['==', ['geometry-type'], 'Polygon'] }),
      V('stream', 'line', 'water', { 'line-color': c.water, 'line-width': byZoom(8, 0.6, 16, 4) }, { filter: ['==', ['geometry-type'], 'LineString'] }),
      ...(c.sat ? [{ id: 'sat', type: 'raster', source: 's', paint: { 'raster-fade-duration': 0 } }] : []),
      V('border', 'line', 'boundaries', { 'line-color': c.rail, 'line-width': 1, 'line-dasharray': [3, 2] }),
      { id: 'area', type: 'fill', source: 'area', paint: { 'fill-color': ['coalesce', ['get', 'c'], ac], 'fill-opacity': ['coalesce', ['get', 'o'], 0.16] } },
      V('build', 'fill', 'buildings', { 'fill-color': c.build, 'fill-outline-color': c.edge, 'fill-opacity': c.sat ? 0 : byZoom(13.5, 0, 14.5, 1) }, { minzoom: 13.5 }),
      { id: 'shade', type: 'fill-extrusion', source: 'shade', paint: { 'fill-extrusion-color': c.dark ? '#000000' : '#2B3A55', 'fill-extrusion-height': ['get', 'h'], 'fill-extrusion-opacity': 0.3, 'fill-extrusion-vertical-gradient': false } },
      V('path', 'line', 'roads', { 'line-color': o.layers.cycle ? ['case', isKind('cycleway'), '#1E9E63', c.path] : c.path, 'line-width': byZoom(14, 0.6, 18, 3.5), 'line-dasharray': [2, 1.2] }, { filter: PATHS, minzoom: 14 }),
      V('rail', 'line', 'roads', { 'line-color': c.rail, 'line-width': byZoom(11, 0.8, 17, 3) }, { filter: ['==', ['get', 'kind'], 'rail'], minzoom: 11 }),
      V('railt', 'line', 'roads', { 'line-color': c.land, 'line-width': byZoom(13, 0.3, 17, 1.6), 'line-dasharray': [3, 3] }, { filter: ['==', ['get', 'kind'], 'rail'], minzoom: 13 }),
      ...road('small', SMALLR, [12, 0.4, 14, 1.6, 16, 6, 18, 18], c.road, c.edge, 13), ...road('mid', MIDR, [10, 0.5, 13, 2.2, 15, 6, 18, 26], c.road, c.edge, 11), ...road('bigr', BIG, [6, 0.6, 11, 1.8, 13, 3.4, 15, 8, 18, 32], c.big, c.bigEdge, 6),
      { id: 'reach', type: 'line', source: 'reach', layout: { 'line-cap': 'round' }, paint: { 'line-color': ['coalesce', ['get', 'c'], ['interpolate', ['linear'], ['get', 'k'], 0, '#12A37A', 0.35, '#8CC63F', 0.65, '#F6B73C', 1, '#E4573D']], 'line-width': byZoom(12, 1.4, 15, 4, 18, 12), 'line-opacity': 0.85 } },
      { id: 'metro-e', type: 'line', source: 'metro', filter: ['==', ['geometry-type'], 'LineString'], layout: { visibility: metroOn ? 'visible' : 'none', 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': c.halo, 'line-width': byZoom(11, 5, 15, 10) } },
      { id: 'metro', type: 'line', source: 'metro', filter: ['==', ['geometry-type'], 'LineString'], layout: { visibility: metroOn ? 'visible' : 'none', 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': ['get', 'c'], 'line-width': byZoom(11, 3, 15, 6) } },
      { id: 'alts', type: 'line', source: 'alts', layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': c.dark ? '#7F8DA0' : '#8B98A8', 'line-width': byZoom(11, 3, 15, 6, 18, 12), 'line-opacity': 0.75 } },
      V('b3', 'fill-extrusion', 'buildings', { 'fill-extrusion-color': c.top, 'fill-extrusion-height': byZoom(14, 0, 15, ['*', 1.15, ['coalesce', ['get', 'height'], 7]]), 'fill-extrusion-base': ['coalesce', ['get', 'min_height'], 0], 'fill-extrusion-opacity': 0.94 }, { minzoom: 14, layout: { visibility: o.three ? 'visible' : 'none' } }),
      { id: 'route-e', type: 'line', source: 'route', filter: ['!=', ['get', 'dash'], 1], layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': c.dark ? '#0B0E13' : '#FFFFFF', 'line-width': byZoom(11, 6.5, 15, 12, 18, 24) } },
      { id: 'route', type: 'line', source: 'route', filter: ['!=', ['get', 'dash'], 1], layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': ['coalesce', ['get', 'c'], ac], 'line-width': byZoom(11, 4, 15, 8, 18, 17) } },
      { id: 'route-d', type: 'line', source: 'route', filter: ['==', ['get', 'dash'], 1], layout: { 'line-cap': 'round' }, paint: { 'line-color': ['coalesce', ['get', 'c'], ac], 'line-width': byZoom(11, 3, 15, 6, 18, 11), 'line-dasharray': [0.1, 1.7] } },
      { id: 'lines', type: 'line', source: 'lines', layout: { 'line-join': 'round', 'line-cap': 'round' }, paint: { 'line-color': ['coalesce', ['get', 'c'], ac], 'line-width': ['coalesce', ['get', 'w'], 4], 'line-opacity': ['coalesce', ['get', 'o'], 1] } },
      { id: 'fog', type: 'fill', source: 'fog', paint: { 'fill-color': c.dark ? '#05070A' : '#5E6B7C', 'fill-opacity': 0.78, 'fill-antialias': false } },
      { id: 'rain', type: 'circle', source: 'rain', paint: { 'circle-color': ['get', 'c'], 'circle-radius': ['interpolate', ['exponential', 2], ['zoom'], 10, ['*', ['get', 'r'], 0.012], 16, ['*', ['get', 'r'], 0.768]], 'circle-blur': 0.9, 'circle-opacity': 0.75 } },
      V('t-road', 'symbol', 'roads', text(c.text, 1.8), { minzoom: 13.2, filter: ['has', 'name'], layout: { 'symbol-placement': 'line', 'text-field': nm, 'text-font': font, 'text-size': byZoom(13, 10.5 * big, 18, 15 * big), 'text-max-angle': 32, 'symbol-spacing': 320 } }),
      V('t-water', 'symbol', 'water', text(c.wtext, 1), { filter: ['has', 'name'], layout: { 'text-field': nm, 'text-font': font, 'text-size': 12.5 * big, 'text-letter-spacing': 0.06, 'text-max-width': 7 } }),
      { id: 'pl', type: 'symbol', source: 'pl', minzoom: 12.5, filter: ['all', ['<=', ['get', 'z'], ['zoom']], ['!', ['in', ['get', 'g'], ['literal', o.hide || []]]]], layout: { 'icon-image': ['concat', 'g-', ['get', 'g']], 'icon-size': byZoom(12, 0.62, 16, 0.86), 'symbol-sort-key': ['get', 'o'], 'text-field': ['step', ['zoom'], '', 13.6, ['get', 'n']], 'text-font': font, 'text-size': byZoom(13, 11 * big, 17, 13 * big), 'text-variable-anchor': ['left', 'right', 'top', 'bottom'], 'text-radial-offset': 1.15, 'text-justify': 'auto', 'text-max-width': 8, 'text-optional': true, 'icon-padding': 3 }, paint: { ...text(c.dark ? ['get', 'ld'] : ['get', 'c'], 1.7) } },
      V('t-place', 'symbol', 'places', text(c.text, 2), { filter: ['any', ['has', 'name:en'], ['!', ['in', 'ا', ['to-string', ['get', 'name']]]]], layout: { 'text-field': nm, 'text-font': font, 'text-size': byZoom(2, 11 * big, 6, 14 * big, 12, 14 * big), 'text-max-width': 7, 'text-letter-spacing': 0.01, 'text-padding': 8 }, maxzoom: 15.5 }),
      { id: 'metro-s', type: 'circle', source: 'metro', filter: ['==', ['geometry-type'], 'Point'], layout: { visibility: metroOn ? 'visible' : 'none' }, paint: { 'circle-color': '#fff', 'circle-stroke-color': ['get', 'c'], 'circle-stroke-width': byZoom(11, 1.6, 15, 3.5), 'circle-radius': byZoom(11, 2, 15, 5.5) } },
      { id: 'metro-t', type: 'symbol', source: 'metro', filter: ['==', ['geometry-type'], 'Point'], minzoom: 12, layout: { visibility: metroOn ? 'visible' : 'none', 'text-field': ['get', 'n'], 'text-font': font, 'text-size': 12.5 * big, 'text-anchor': 'left', 'text-offset': [0.9, 0], 'text-max-width': 7 }, paint: text(c.dark ? '#fff' : '#111', 2) },
      { id: 'dots', type: 'circle', source: 'dots', paint: { 'circle-color': ['coalesce', ['get', 'c'], ac], 'circle-radius': ['coalesce', ['get', 'r'], 7], 'circle-stroke-color': '#fff', 'circle-stroke-width': 2.5 } },
      { id: 'dots-t', type: 'symbol', source: 'dots', layout: { 'text-field': ['coalesce', ['get', 't'], ''], 'text-font': font, 'text-size': 12.5 * big, 'text-offset': [0, 1.1], 'text-anchor': 'top', 'text-max-width': 9 }, paint: text(c.text, 2) },
      { id: 'planes', type: 'symbol', source: 'planes', layout: { 'icon-image': 'plane', 'icon-rotate': ['get', 'd'], 'icon-rotation-alignment': 'map', 'icon-allow-overlap': true, 'text-field': ['get', 'n'], 'text-font': font, 'text-size': 12, 'text-offset': [0, 1.4], 'text-anchor': 'top', 'text-optional': true }, paint: text(c.text, 2) },
    ],
  };
}
