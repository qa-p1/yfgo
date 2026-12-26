# How the app is put together

For whoever writes the next page. `docs/architecture.md` has the plan, this page the names as they are in the code.

## A page

- A folder has `routes.dart` with one `PartOfApp`: its `routes` (made with `yfRoute`), its `entries` (what search, "All tools",
  "Everything it does" and Ctrl K find, with the numbers of `docs/features.md`), `start` (listeners for the whole life of the app)
  and `over` (small things over the map on the start page). `lib/parts.dart` lists all folders.
- `yfRoute('/path', (context, state) => Page())` lies over the one map. `context.push('/path', extra: …)`, back with
  `Navigator.maybePop`. Only `/`, `/around`, `/saved`, `/trips`, `/you` have the bottom bar.
- A page is `MapPage(head: Column[PageTop(w('Title')), …], children: [blocks], rest: SheetRest.half, bottom: YfPrimaryButton(…),
  onMap: …)`. It is the sheet on a phone and the side panel in a wide window. Never use another sheet, `Scaffold` or full page.
- What a page draws on the map it takes away in `dispose`: `map.wipe(['dots'])`.
- Feature folders do not import each other (`dart run tool/check_imports.dart`). They go through `core/`, `map/`, `world/`, the doors
  `Search`, `Place`, `Directions`, and by route name. What two folders need goes into `core/`.
- Cards for the start page and the first chip: `homeCards` and `nextChip` in `lib/home_page.dart`, overridden in `lib/app.dart`.

## State and data

- `Setting('part.name', usual)` next to where it is used. `ref.watch(setting(x))`, `ref.read(settingsProvider.notifier).put(x, v)`.
- `core/db/db.dart`: rows of JSON per `Table`, with undo for 30 days. `rowsProvider(Table.x)`, `Db.put`, `Db.remove`, `Db.undo`.
- `Spot` (`core/spot.dart`) is a place as pages hand it on. `engineProvider` gives `Engine{tiles, index, roads}`: regions first.
- `meProvider` is where the person is. `ref.read(meProvider.notifier).need(this, Need.guide)` keeps the sensor awake, see the file.
- Outside of `build`, wait for a provider with `ref.sure(p.future)` and not `ref.read(p.future)`, which can wait for ever (`core/sure.dart`).
- `Awake.keep(this)` keeps the screen on and `Running.on(this, …)` keeps yfgo alive in the back. Both know who else needs it.
- `Latest` runs one question at a time and stops the one before. Errors are `AppFailure`. `Clock.now()` instead of `DateTime.now()`.
- Internet only through `YfClient` (`core/net/client.dart`) with a `Why`. A new host is a line in `assets/sources.json`.
- `w('English words {n}', {'n': 3})` and `wn(n, 'one', 'many')` for every word on screen. English is the key. `Amounts` for distances,
  times, money.

## The map

`ref.read(mapProvider)` is `MapHands`: `fly`, `fit`, `glide`, `put(overlay, geojson)`, `line`, `shape`, `mark(pins)`, `wipe`,
`addLayers`/`removeLayers`, `thingsAt`, `onTap` (return true to keep the tap), `follow`, `picture`. Overlays are made in `style.dart` and
stay when the look changes. A layer with tiles of its own registers `MapTiles.give('name', …)` and uses `yfgo://name/{z}/{x}/{y}`.

## Trying it

- `flutter build linux --debug`, then `tool/try.sh OUT.png 390x844 6` runs it on the test region without a screen and takes a picture.
  `CLICKS="195,690;wait:1;type:cafe;shot:/tmp/x.png;drag:195,650,195,200"` does things first. `YFGO_ROUTE=/directions` opens a page.
  `YFGO_FAKE=1` is set by it. Look at the picture beside `prototype/screens/`.
- Widget tests: `test/app.dart` has `pumpApp(tester, size:, route:, extra:)`, `settle`, `until`. The core, index and streets are real, the
  map is a plain field. `box.read(mapProvider).drawn` has what is on the map.
- After a change in `rust/bridge/src/api`: `flutter_rust_bridge_codegen generate --no-dart-fix`
  (version 2.13.0, very noisy: send it to a file), `dart format -l 120 lib/core/bridge`, `cargo fmt`, then `cargo build -p rust_lib_yfgo` for the tests.
  A `Yf…` name must be used once only across all api files.
- In widget tests, do not `await` a change of the database inside `tester.runAsync` while a page listens to it: the page's question waits
  for the time of the test and holds the database. Start it with `.ignore()` and wait with `untilTrue(t, () => …)`.

## Trying to break it

`test/break_test.dart` opens every page with real and with missing things and presses, holds, pulls, types and goes back without
sense, in six worlds: nothing found, no connection and no place, a small phone with large words, answers of nonsense on a wide
screen and on its side, and servers in trouble. Another way of being senseless is `BREAK=12`, one world is `BREAK_PART=1/6`, one
page is `BREAK_ONLY=/trips`. Eleven rounds were run, and the last one found nothing.

`rust/core/tests/nonsense.rs` does the same to the core: what nobody types, and places where nobody stands.

What a test cannot see was looked at in pictures: every layer of the map from a street to a continent.

## Whether search finds what the map shows

A shop stood on the map and search did not know it. Three things were wrong. Places that one open list alone knows are drawn from
close by, but were left out of the search unless nearly their whole name was typed. The places around came late, once, for a small
circle, and the answer was not made again with them. And what the internet gave was shown however far away it was.

- `rust/core/src/search/find.rs`: all that is drawn is searched by any of its words. What only sounds like the words comes after
  what has them. A place that few people know loses with the distance.
- `lib/world/area_online.dart`: the places come in squares of a quarter of a degree, the best known of each first. A search has the whole
  square, a list and a page begin with the first.
- `lib/search/finder.dart`: the search is made again when places arrive, `coming` says that they are on their way.

`rust/core/tests/found.rs` types the names of real places in four cities in six ways and asks for nearly all of them among the
first five. To measure any file, or to look at the answers to some words:
`cargo run --release -p yfgo-core --example recall -- LON,LAT KM HOW_MANY FILE.yfs`, with `ASK="words;other words"` for the answers.
