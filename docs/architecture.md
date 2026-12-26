# yfgo: how it is built

The parts of the app, where they are, and the exact names that the tasks in `plan.md` use between them.

## In short

- **Flutter** draws every page. **`maplibre` 0.5.0** draws the map on all five systems, with its own fast engine.
- **Rust** (`rust/core`) does all thinking about map data: areas, tiles, search, routes, matching, geometry, sun, codes. It is
  reached through `flutter_rust_bridge` 2.13.0. It has no network and no clock of its own, so every part can be tested.
- **Dart** does the network, the database, the sensors, the voice, the pages.
- **No server.** The world is made once a month by GitHub Actions into files of this repository's releases. The app asks for
  byte ranges of them.

## Folders

```text
lib/
  main.dart  app.dart
  core/        log, errors, settings, net, db, sheet, words, test helpers
  map/         the map widget, looks, layers, gestures, camera, markers
  world/       regions, downloads, updates
  search/  place/  directions/  guide/  walk/  bike/  transit/  vehicle/
  saved/  trips/  diary/  together/  outdoor/  sky/  tools/  make/  local/  fix/  safe/  desk/  system/  fun/
rust/
  core/        area, tiles, search, route, transit, match, geo, sky, codes, pack
  bridge/      what Dart sees, nothing else
  world/       the program that makes the world files, runs on GitHub Actions
packages/yf_kit/
integration_test/
tool/
```

**Who may import whom.** `core` imports no other folder of `lib`. `map` and `world` import `core`. A feature folder imports
`core`, `map`, `world`, and `search/search.dart`, `place/place.dart`, `directions/directions.dart`, which are the only doors into
those three. Feature folders do not import each other. `tool/check_imports.dart` proves it.

## Packages

Newest versions that were checked on 24 December 2026. Licences are free for an MIT app.

- **Map:** maplibre 0.5.0, pmtiles 2.2.0
- **App:** flutter_riverpod 3.5.0, go_router 18.2.1, drift 2.36.0, flutter_rust_bridge 2.13.0, audio_session 0.2.4, app_links
  7.2.2, share_plus 13.3.1, file_picker 13.6.3
- **Phone:** geolocator 14.2.0, sensors_plus 7.1.1, flutter_compass 0.8.1, flutter_foreground_task 11.0.3, home_widget 0.11.0,
  mobile_scanner 7.5.1, google_mlkit_text_recognition 1.0.3 (phones only), flutter_blue_plus 2.3.17, health
  14.0.0
- **Voice:** flutter_tts 4.2.5 for the system's voice, sherpa_onnx 2.0.4 for the natural ones and for listening
- **Rust:** pmtiles 0.28.1, fast-mvt 0.8.1, opening-hours 2.1.6, digipin 0.0.5, gtfs-structures 0.52.1, raptor 0.2.0, memmap2, zstd,
  fst, parquet (only in `world`)

`google_mlkit_text_recognition` and `health` are asked for only at the moment they are used.

## The world files

`.github/workflows/world.yml` runs once a month and by hand. It makes one release `world-YYYYMM`, keeps the last two, and
writes `world.json`, a small list that the app reads. Files are cut into parts of 1.9 GB, because a release file may be at most
2 GB. A part is copied as a stream, so a runner never needs its size on disk.

- **`map`**: the open planet map of that day, PMTiles 3, unchanged, about 71 parts. Matrix jobs, eight at a time.
- **`routes`**: all BRouter files one after the other, with a list of names and places, about 6 parts.
- **`places`**: made by `rust/world`. Overture Places, Foursquare and All the Places joined with QRank and brands, in cells of 1 by 1 degree, each cell zstd.
- **`world-small`**: 25 MB. Map of the whole world to zoom 6, the 60,000 most known towns, sights, stations and airports with
  names in 40 languages, country facts, word lists. It is part of the app, so a fresh app without internet has a world.

`world.json`:

```json
{"v":1,"made":"2026-12-24","sets":{"map":{"part":1900000000,"size":134000000000,"parts":["https://…/map.000"]},"routes":{},"places":{}}}
```

**The map of a place that is not on the device** comes from two sources, and the first answer counts. OpenFreeMap is asked first,
because one question is one piece there. Our own file on GitHub is asked beside it when it is late, away or already known to be
quicker: there a piece costs up to three questions, for the address of the part, the directory and the piece.
`docs/findings.md` has the numbers.

- `assets/world.start` has the front of `world.json` and the first directories of the planet map, so the first own piece needs no question before
  it. `assets/world.places` has where each cell of the places begins. `tool/world_start.py` makes both. When a newer world is out, the
  list of the net replaces them while the app runs.
- A piece that nobody looks at any more is taken back at once if it is not coming in yet (`_Load` in `world/online.dart`). So the line is free
  for what is on the screen.
- The places of a large city are hundreds of thousands. The best known of each square come first, as a region `h<x>_<y>`, the whole square
  `q<x>_<y>` only for a search in it or for a place that is not among them (`world/area_online.dart`). `best` gives the first, `growing` both.
- `placeProvider` gives a page at once. `groundProvider` brings what needs the map piece, such as address, outline and height, alone.

## A region on the device

```text
regions/<id>/
  region.json     name, shape, parts with version and size, date
  map.pmtiles     the pieces inside the shape
  routes.rd5s     the cells inside the shape with a margin of 10 km, by 5 degree file
  places.yfs      the search index
  heights.pmtiles satellite.pmtiles stories.db times.yft    when chosen
```

The search index is made on the device while the region loads: places from the world file, plus names, streets and house
numbers from the map pieces, joined into one. So only two downloads are needed for a full search. 42,000 places take about 2 s.

Regions may lie over each other. For one map piece the newest wins. The online map is read through the same `Tiles` with a
cache of 512 MB, so walking out of a region is not seen.

## Names in Rust

`rust/core/src/lib.rs` gives exactly these. Points are `(lon, lat)` in degrees, distances in metres, times in seconds, moments in
Unix seconds.

```rust
// area: any shape, any size. Start: reference/area
pub fn pieces(source: &mut dyn Source, shape: &Shape, deepest: u8) -> Result<Pieces>;
pub fn write_region(source: &mut dyn Source, pieces: &Pieces, to: &Path, on: &mut dyn FnMut(Progress) -> Go) -> Result<()>;
pub fn changed(old: &Path, source: &mut dyn Source, shape: &Shape) -> Result<Pieces>;

// tiles: many files, one map
pub struct Tiles; impl Tiles { pub fn open(files: &[PathBuf]) -> Result<Self>; pub fn get(&self, z: u8, x: u32, y: u32) -> Option<Vec<u8>>; }

// search. Start: prototype/source/engine.js, smartFind and understand
pub struct Index; impl Index {
    pub fn open(files: &[PathBuf]) -> Result<Self>;
    pub fn find(&self, ask: &Ask, stop: &Stop) -> Answer;
    pub fn near(&self, at: Point, kinds: &[Kind], within: f64, most: usize) -> Vec<Place>;
    pub fn at(&self, at: Point) -> Address;
}
pub struct Ask { pub words: String, pub me: Option<Point>, pub view: Bounds, pub when: i64, pub language: String, pub yours: Vec<Yours>, pub only: Filter }
pub struct Answer { pub lead: Option<Hit>, pub kinds: Vec<Kind>, pub near: Vec<Hit>, pub far: Vec<Hit>, pub understood: Vec<Chip> }
pub struct Hit { pub place: Place, pub metres: f64, pub more: Vec<PlaceId>, pub why: Why }
pub struct Why { pub words: f32, pub near: f32, pub known: f32, pub you: f32, pub now: f32 }

// route. Start: reference/route
pub struct Roads; impl Roads {
    pub fn open(folders: &[PathBuf]) -> Result<Self>;
    pub fn ways(&mut self, trip: &Trip, stop: &Stop) -> Result<Vec<Found>>;   // up to three, only when they differ
    pub fn again(&mut self, from: Point, heading: f32, old: &Found) -> Result<Found>;
    pub fn reach(&mut self, from: Point, by: By, limit: f32) -> Result<Reach>;
    pub fn matched(&mut self, track: &[Fix]) -> Matched;
    pub fn order(&mut self, stops: &[Point], fixed: &[bool], by: By) -> Result<Vec<usize>>;
    pub fn round(&mut self, from: Point, seconds: f32, by: By, seed: u64) -> Result<Found>;
    pub fn shaped(&mut self, line: &[Point], by: By) -> Result<Found>;
}
pub struct Trip { pub stops: Vec<Point>, pub by: By, pub wish: Wish, pub vehicle: Option<Vehicle>, pub avoid: Avoid, pub blocked: Vec<Shape>, pub when: i64, pub extra: Extra }
pub enum Wish { Fast, Short, Quiet, Shade, Lit, NoSteps, NewStreets, CleanAir }

// guide: where am I on the way, what to say
pub struct Guide; impl Guide { pub fn new(way: Found, words: &Talk) -> Self; pub fn at(&mut self, fix: Fix) -> Now; }
pub struct Now { pub on: Point, pub left: f64, pub arrive: i64, pub turn: Turn, pub then: Option<Turn>, pub lanes: Vec<Lane>, pub limit: Option<u8>, pub ahead: Vec<Alert>, pub say: Option<Say>, pub off_way: bool }

// transit
pub struct Times; impl Times { pub fn open(files: &[PathBuf]) -> Result<Self>; pub fn plan(&self, trip: &Trip) -> Vec<Ride>; pub fn board(&self, stop: &str, when: i64) -> Vec<Leave>; }

// small things without state
pub mod sky { pub fn sun(at: Point, when: i64) -> Angles; pub fn day(at: Point, date: i64) -> SunDay; pub fn moon(when: i64) -> Moon; pub fn shade(buildings: &[Building], sun: Angles) -> Vec<Shape>; }
pub mod codes { pub fn read(text: &str, near: Point) -> Option<Point>; pub fn write(at: Point, form: Form) -> String; }
pub mod files { pub fn read(name: &str, data: &[u8]) -> Result<Layer>; pub fn write(layer: &Layer, form: FileForm) -> Vec<u8>; }
```

`Stop` is a flag that a newer request sets. Long loops look at it every 256 steps.

**Bridge rules.** `rust/bridge` only turns types over and runs work on a pool of two threads, one for search and one for ways, so a
long way never holds up a letter. Large answers go over as bytes.

## Names in Dart

- `core/net/client.dart`: `YfClient.get(Uri, {required Why why, Range? range, Duration? keep})`. The only way to the network. It
  counts, limits each host as `docs/sources.md` says, caches, writes "Who it talked to", and throws `OnlyOffline` when the
  switch is on. A test fails if `http`, `dio` or `HttpClient` is used anywhere else.
- `core/db/db.dart`: drift. Tables `places`, `lists`, `trips`, `days`, `tracks`, `visits`, `searches`, `vehicles`, `fills`, `alerts`,
  `learnt`, `asked`, `undo`. Every row has `id` (UUID 7), `changed` and `gone`, so devices can join their data.
- `core/sheet/map_sheet.dart`: from `reference/sheet`. `core/sheet/map_page.dart`: `MapPage(head:, children:, onMap:)`, which every
  page over the map is. It picks the sheet or the side panel.
- `map/yf_map.dart`: `YfMap` and `mapProvider` with `MapHands`: `fly`, `fit`, `mark`, `line`, `shape`, `follow`, `look`, `layer`,
  `picture`. It pads itself with `MapSheetController.height`.
- `map/layers/layer.dart`: `MapLayer(id, title, icon, sources, layers, start, control)`. A new one is one object, given to `MapLayers.add` in the
  `start` of a part. `layersProvider` puts it on and takes it off.
- `tools/tool.dart`: `abstract class MapTool` with `start`, `tap`, `end`, `head`, `body`. The page of a tool ends its marks.
- `search/search.dart`: `searchProvider`, `Search.ask(String)`, `Search.near(Kind)`, `Search.pick({required String title})`.
- `directions/directions.dart`: `Directions.open(to, {from, by, wish, stops})`, `waysProvider`.
- `guide/guide_service.dart`: runs as a foreground service on Android and with background location on iOS, owns `Guide`, voice
  and lock screen. It lives without a page.
- `world/regions.dart`: `regionsProvider`, `engineProvider` (one index, one road net and one map over all regions). `world/download.dart`:
  `downloadsProvider`. `world/sizes.dart`: the size of a shape while a finger draws. `world/area_online.dart`: places and streets of an area that is
  not saved, as small regions beside the real ones. Files of a region have their version in the name, so a newer one never goes over one that is open.
- `world/online.dart`: `farPiecesProvider`, and `aheadProvider` with `along(line)` for the way that is being driven.

## How the hard parts work

**Size while drawing.** The directories of the map file for a country are about 1 MB and are kept. `pieces` then takes some
milliseconds, so the size follows the finger. Routes, search and heights are estimated from tables per square kilometre in
`world.json` and corrected at the end.

**Search index (`places.yfs`).** One file, mapped into memory: a list of places by square of the map, an `fst` of all words with
their places, three letter pieces for typing errors, a sound key per script, and a rank for each place. `find` first takes exact
and beginning words near you, then the wider ones, and stops at the time limit with the best so far.

**Same place once.** Two places are one if they are within 80 m and their names are more than 0.82 alike without the words of
their kind, or within 200 m with the same phone or website. OpenStreetMap gives the position and hours. All the Places,
Overture and Foursquare, in this order, give what it lacks: hours, phone, website and missing places. `reference/places` has the code that was used for the prototype.

**Ways.** A search over streets from both ends, with landmarks for the lower bound. Three ways: the best, then with the streets
of the first made 1.4 times as dear, kept if less than 60 percent is shared and it is at most 25 percent longer. The search tree
is kept in guidance, so a new way after a wrong turn starts from it. If a region has no route file, streets are taken from the map
pieces (`prototype/source/engine.js`, `Streets`).

**Names and lanes of streets** are not in the route files. They are matched from the map pieces: the street line within 12 m and
20 degrees.

**Matching.** A hidden Markov model over the streets within 50 m of each fix, with speed and heading. In a tunnel it goes on with the
last speed for up to 3 minutes.

**What to say.** `Talk` has templates per language in `assets/talk/<language>.json`, 24 languages at first. A turn is said three
times at most: at 25 s, at 8 s and at the turn, moved apart if another turn is near. Landmarks come from `Index::near` at the
corner: a place that is known, has a name of at most three words, and is seen from the way.

**Shade.** Outlines of buildings moved away from the sun, height divided by the tangent of its angle. A street's shade is the
share of its line inside them, worked out only for the streets that the search touches, and kept for a quarter of an hour.

**Devices together.** Your own devices, sharing where you are, shared lists and convoys all use one part, `core/link`. Devices find
each other in the same Wi-Fi with mDNS. Elsewhere they meet over WebRTC, with the first message through a public Nostr relay,
encrypted, from a list of five. The key is in the link or the code on the screen, never on a relay. When no direct way exists, the
same relays carry the small encrypted messages. No server of ours.

**A link for people without the app** opens a page on this repository's GitHub Pages that has MapLibre and reads the same
encrypted messages with the key from the part of the link after `#`, which browsers do not send.

**Car.** Android Auto through the `androidx.car.app` library in Kotlin, with the same `Guide`. For testing it needs unknown sources to
be on in Android Auto, and the app says how. CarPlay is behind the build flag `YFGO_CARPLAY`.

## Security

- Files from others (GPX, KMZ, regions from a friend, trips) are read with size limits, and names inside archives never become
  paths.
- The diary and the backup are encrypted with a key in the system's key store. The backup file has the person's own words.
- Links that open the app only show something. They never save, delete or start sharing by themselves.
