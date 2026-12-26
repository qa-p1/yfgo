# yfgo: the plan

The plan yfgo was built by, kept for its reasons and numbers. The boxes were not kept up: what is done is ticked in `features.md`, and the state is
in `../HANDOFF.md`.

**Goal:** everything in `spec.md` and all 272 features in `features.md`, on all five systems, in **one release**.

**Read first:** `../AGENTS.md`, `spec.md`, `features.md`, `architecture.md`, `sources.md`, `design.md`.

**The result:** a draft GitHub release `v1.0.0` with a build for every system and every feature in it. There is no smaller first
version and no list of things for next time.

**A task has** Files (make these), Needs (what comes first), Features (numbers in `features.md`: each must do exactly what is
written there), Tests (write first), and Done when (seen to work). Names others use are in `architecture.md`; keep them exact. Tick a
box when everything under "What done means" in `AGENTS.md` is true.

**True for every task**

- Free only. No server of ours. Every request goes through `YfClient`.
- Offline features are tested with "Only offline" on and the Delhi test region.
- Every page over the map is a `MapPage`. Every tool is a `MapTool`. Every layer is a `MapLayer`.
- Every screen follows "Every screen" in `design.md` and gets a picture test in light, dark, 320 px, sideways and large text.
- Android 24+, iOS 15+, Windows 10 22H2+, macOS 13+, Ubuntu 22.04 or like it.

**Order.** F first, in number order. Then the four things that matter most: M, O, S, P, G, D, in this order or side by side (O1 before
S1, S before P, G before D). Then U, which makes these perfect before anything else is added. Then W, B, T, V, L, J, Y, C, H, A, X, K, N,
E, Q, Z, in any order and side by side. R is last.

## Easy to miss

Each needs a test in the task named.

1. The keyboard covers the field or the results, on a small phone with a suggestion row (F4, S4).
2. A quick second finger, a cancelled touch, or a call bar while the sheet moves (F4).
3. A result from another country stands above one near by (S2). An answer from an old letter comes after a newer one (S4).
4. No location, a location that is switched off, only a rough one, or one from an hour ago: the map still opens and says it calmly
   (M2).
5. A way over the edge of two regions, over the line of 180 degrees, and at places with no streets (G1).
6. A way that starts on a street for which only leaving is allowed, in a car park, or on a bridge over the wanted street (G1, D2).
7. A phone that kills apps in guidance: the way is still there after opening it again (D1).
8. A tunnel, a parallel street, a stop at lights, a jump of the position by 200 m (D2).
9. Hours over midnight, holidays, lunch breaks, other time zones, a clock that changes in summer (P2).
10. Names in two scripts, right to left, with emoji or very long (M1, S1).
11. The disk is full, the network goes, or the app is closed in the middle of a download (O3).
12. Two devices change the same list while both are offline (C4).
13. A file from somebody else that is broken, huge or has names with `../` (G7, O5).
14. Miles, yards, feet, 12 hours, and the comma in numbers (F2).
15. An old region with a new app, and a new region with an old app (O4).
16. The battery saver, low memory, and a hot phone: fewer frames, no crash (U3).

---

# F: foundation

### [ ] F1: Project, checks and builds

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/F.md` says what is missing.

**Files:** the Flutter project, `rust/{core,bridge,world}`, `rust_builder/`, `.github/workflows/{test,build}.yml`,
`tool/check_imports.dart`, `lib/main.dart`, `lib/app.dart`, `lib/core/log.dart`

- [ ] `flutter create --org io.github.qap1 --platforms android,ios,windows,macos,linux --project-name yfgo .`, keeping the files of this
      pack. Lowest systems as above. Page width 120. Leave `rust_builder/cargokit`, `build` and `packages` out of the analyser.
- [ ] Packages with exactly the versions in `architecture.md`. `flutter_rust_bridge_codegen integrate` with the crate `rust/bridge`.
- [ ] `check_imports.dart` proves "Who may import whom", no `print`, and no network outside `core/net`.
- [ ] Icons for all systems from `assets/icon/icon.svg`.
- [ ] `test.yml` runs every check of `AGENTS.md`. `build.yml` makes APKs for each processor, an unsigned IPA, a Windows installer, a DMG,
      an AppImage and a deb, and takes the input `release` to make or update the draft release.

**Done when:** the app opens on all five systems in CI and shows the version of `rust/core`, with a picture kept as an artifact.

### [ ] F2: Client, database, settings, words

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/F.md` says what is missing.

**Files:** `lib/core/net/client.dart`, `lib/core/net/sources.dart`, `lib/core/db/`, `lib/core/settings.dart`,
`lib/core/errors.dart`, `lib/core/words/`, `assets/sources.json`

**Features:** private-1, private-2, private-3, offline-10

**Tests:** a host is asked no more often than its limit; the same question twice in its keep time asks once; "Only offline" throws before
a socket opens, for every source; a position in a weather request is rounded to 10 km; no secret or position in the log; numbers,
distances and hours in 12 regions of the world; undo brings back every kind of row for 30 days.

**Done when:** "Who it talked to" shows live requests with host, count, size and reason. Words are in `lib/core/words/en.arb` from the
start, and 24 more languages are added in R1.

### [ ] F3: Rust bridge and the Delhi test region

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/F.md` says what is missing.

**Files:** `rust/bridge/`, `lib/core/rust.dart`, `test/region/delhi/`, `lib/core/fake.dart`

- [ ] Two threads, one for search and one for ways, and `Stop` for both.
- [ ] A test region of 6 by 6 km around Connaught Place, made by `tool/test_region.dart`: map, routes, places, heights. Under 8 MB, in
      the repository. `YFGO_FAKE=1` runs the whole app on it with recorded answers.

**Tests:** a stopped search ends in under 5 ms; an error in Rust reaches Dart as an `AppFailure`; no panic ends the app.

### [ ] F4: Shell, sheet and pages

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/F.md` says what is missing.

**Files:** `lib/core/sheet/{map_sheet,map_page,side_panel}.dart`, `lib/app_shell.dart`, `lib/router.dart`,
`test/core/sheet_test.dart`

**Features:** fast-3, safe-8, pc-1

- [ ] Start from `reference/sheet`, with all its tests. `MapPage` picks the sheet, or the side panel when it is wide or sideways.
- [ ] Bottom bar with icons only. Back goes to the page before, with its words, list place and sheet place.
- [ ] The keyboard closes with a pull, a tap outside and return, on every page. One test walks all routes and proves it.

**Tests:** the nine of the reference; the same 500 pulls with a real page of each kind; an iPhone SE, a small Android phone with a 3 button
bar, a fold that opens while the sheet moves, a tablet, a window that gets narrow; after opening search the first three results are
above the keyboard on each of them; both hands of a screen reader can move the sheet.

**Done when:** a film of the sheet on an Android and an iOS machine in CI shows no step and no gap, and frames stay under 8 ms.

### [ ] F5: The map

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/F.md` says what is missing.

**Files:** `lib/map/yf_map.dart`, `lib/map/hands.dart`, `lib/map/tiles.dart`, `rust/core/src/tiles.rs`, `assets/glyphs/`,
`assets/world-small/`

**Features:** fast-1, fast-2

- [ ] `YfMap` on `maplibre` 0.5.0, with tiles from `Tiles` through one local source: regions, then cache, then the internet.
- [ ] Glyphs of Bricolage Grotesque, with Noto for the other scripts. Signs from the kit's icons.
- [ ] The map is made before the first page is drawn. It opens where the person was, and flies only if they are now far away.

**Tests:** first map under 1 s from a cold start on the CI phones; the same without internet; the map draws nothing while nothing changes;
the credit is always readable.

### [ ] F6: Picture tests

**State, 25 December 2026:** not started.

**Files:** `test/pictures/`, `tool/pictures.dart`

- [ ] `screenPicture(name, widget)` makes phone and computer pictures in light and dark at the sizes of `prototype/screens/`, and
      `tool/pictures.dart` puts each beside its prototype picture in one page, for looking at.

### [ ] F7: The world files

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/O.md` says what is missing.

**Files:** `rust/world/`, `.github/workflows/world.yml`, `lib/world/sources.dart`

- [ ] As in "The world files" in `architecture.md`. Parts are streamed. A job that fails goes on where it stopped. `world.json` is written
      last, so the app never sees half a world. The two newest are kept.

**Tests:** on a small world of three degrees: parts joined are the same bytes; a place is in the right cell; a range over two parts.

**Done when:** a real run is finished and a region of Delhi loads from the release.

# M: the map

### [ ] M1: Looks and names

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/M.md` says what is missing.

**Files:** `lib/map/looks/`, `lib/map/style.dart` **Features:** map-1, map-7, map-8, map-9, safe-7, smart-13

**Tests:** all eight looks are valid styles; words on the map reach a contrast of 4.5; names in 12 languages and scripts; known places come
up two zoom steps before unknown ones; three kinds of colour blindness keep the kinds of streets apart.

### [ ] M2: Hands and where I am

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/M.md` says what is missing.

**Files:** `lib/map/gestures.dart`, `lib/map/me.dart`, `lib/core/location.dart` **Features:** map-10, map-11, map-14, map-15, fast-4

**Tests:** one finger zoom, edge zoom, turn and tilt do not start each other; the arrow does not shake while standing; every state of the
permission has a calm answer; the location sleeps when nobody needs it.

### [ ] M3: Buildings, shadow, mountains, floors

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/M.md` says what is missing.

**Files:** `lib/map/three.dart`, `rust/core/src/sky/`, `lib/tools/sun_tool.dart` **Features:** map-2, map-3, map-4, map-6, sky-4

**Tests:** the sun at 12 places and dates within 0.1 degree of the NOAA numbers; shadows of 3,000 buildings in 30 ms; buildings that are lines
or points are left out.

### [ ] M4: Layers

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/M.md` says what is missing.

**Files:** `lib/map/layers/`, `lib/map/layers_sheet.dart` **Features:** map-5, find-16

**Tests:** each layer goes on and off without a trace, survives a change of look, and says when it needs the internet.

### [ ] M5: Two maps and old maps

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/M.md` says what is missing.

**Files:** `lib/map/compare.dart`, `lib/map/time_machine.dart` **Features:** map-12, map-13

# O: offline

### [x] O1: Any shape, any size

**Files:** `rust/core/src/area/`, `lib/world/draw_page.dart`, `lib/world/size.dart` **Features:** offline-1, offline-2, offline-3,
offline-4

- [ ] Start from `reference/area`. Shapes: a list of countries and states with their borders, a circle, a finger line, a band along a way.

**Tests:** the size changes in under 100 ms while a finger draws; the size said is within 3 percent of the size on disk; a shape that
crosses itself; a shape over 180 degrees.

### [x] O2: Making a region

**Files:** `rust/core/src/pack/`, `rust/core/src/area/write.rs` **Features:** smart-12, fast-6

- [ ] Map pieces, route cells with a margin, places joined from both sources (`reference/places`), streets and house numbers from the
      pieces, into the files of `architecture.md`.

**Tests:** the region opens in go-pmtiles and is the same bytes as the source; one place once, on a set of 200 pairs that are the same and
200 that are not; a region of 1 million places is made with under 200 MB of memory.

### [ ] O3: Downloads

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/O.md` says what is missing.

**Files:** `lib/world/download.dart`, `lib/world/offline_page.dart` **Features:** offline-7, offline-11, offline-6

**Tests:** closed at 10 random moments it goes on where it was; no network, a full disk, a changed file on the server; parts together at
the highest speed, but only two at a time; a notice with the progress on phones.

### [ ] O4: Updates

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/O.md` says what is missing.

**Files:** `lib/world/update.dart` **Features:** offline-5

**Tests:** a month later only changed pieces are loaded; the old region works until the new one is whole; old and new formats.

### [ ] O5: Regions from hand to hand

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/O.md` says what is missing.

**Files:** `lib/world/share.dart`, `lib/world/move.dart` **Features:** offline-8, offline-9

# S: search

### [ ] S1: The index

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/S.md` says what is missing.

**Files:** `rust/core/src/search/{build,index,words}.rs`, `assets/kinds.json` **Features:** find-4

**Tests:** 5 million places in under 450 MB on disk; opened in under 20 ms; names in Hindi, Arabic, Chinese, Greek and Cyrillic are found from
Latin letters; streets and house numbers; every kind has words in 25 languages.

### [ ] S2: Finding and putting in order

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/S.md` says what is missing.

**Files:** `rust/core/src/search/{find,rank}.rs` **Features:** smart-1, smart-2, smart-3, smart-4, smart-5, smart-6, smart-11, find-2

- [ ] Exactly the rules under "Smart search" in `spec.md`. Start from `smartFind` in `prototype/source/engine.js`.

**Tests:** every case under "Cases that are tests"; the 12 things that must always be true, each with ten made up regions; first answer in
50 ms at 5 million places.

### [ ] S3: Sentences, codes and links

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/S.md` says what is missing.

**Files:** `rust/core/src/search/ask.rs`, `rust/core/src/codes/`, `lib/search/links.dart` **Features:** find-3, find-11, find-12,
smart-15, local-4

**Tests:** 60 sentences in English, Hindi and mixed words, with the chips they must give; every code there and back at 1,000 places; 40 real
links of Google Maps, Apple Maps, OpenStreetMap, WhatsApp and geo:, also short ones; "39J-49L-L8T4" is the DIGIPIN of its place.

### [x] S4: The search page

**Files:** `lib/search/{search,search_page,result_row}.dart` **Features:** find-1, find-14, find-15, smart-7, smart-14, smart-16

**Tests:** typing 30 letters quickly shows only the answer to the last; later results come below and nothing moves; back returns to the same
list; the field and three results stand above the keyboard; no result offers three ways on.

### [ ] S5: Around, filters, along the way, voice, pictures

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/S.md` says what is missing.

**Files:** `lib/search/{around_page,filters_sheet,along_page,mic,picture}.dart`, `test/data/searches.json` **Features:** find-5, find-6,
find-7, find-8, find-9, find-10, find-13

- [ ] The set of 300 searches in ten cities, each with what must be among the first three. It tunes the numbers and is run in every
      build.

**Tests:** minutes added on the way are real, by two ways each; the emergency row works offline in 25 countries; the set is at 90 percent or
more in the first three, and none of the 300 leads with another country by mistake.

# P: a place

### [ ] P1: The card

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/P.md` says what is missing.

**Files:** `lib/place/{place,place_page,facts}.dart` **Features:** place-1, place-3, place-9, place-11, place-14, private-4, private-6

### [x] P2: Hours

**Files:** `rust/core/src/hours.rs`, `lib/place/hours.dart` **Features:** place-2, smart-9, smart-11

**Tests:** 300 real hours texts; holidays of 30 countries; over midnight; the arrival in another time zone; prayer times.

### [ ] P3: Pictures, words, street, reviews

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/P.md` says what is missing.

**Files:** `lib/place/{pictures,story,street,reviews}.dart` **Features:** place-4, place-5, place-6, place-7, place-8

### [ ] P4: Yours and sharing

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/P.md` says what is missing.

**Files:** `lib/place/{mine,share_sheet,best_time}.dart` **Features:** place-10, place-12, place-13, together-7

# G: getting there

### [ ] G1: Ways

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/G.md` says what is missing.

**Files:** `rust/core/src/route/` **Features:** go-7, go-9

- [ ] Start from `reference/route`. Add both ends, landmarks, three ways, names and lanes from the map pieces, start and end in the middle
      of a street, and the fallback on the map's own streets.

**Tests:** those of the reference; 200 trips in ten cities within 8 percent of the length that a public Valhalla or OSRM server gave,
recorded once; the times of `spec.md`; "Easy to miss" 5 and 6; damaged files.

### [ ] G2: Wishes and vehicles

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/G.md` says what is missing.

**Files:** `rust/core/src/route/cost.rs`, `lib/vehicle/garage.dart` **Features:** go-2, go-5, go-10, go-11, vehicle-4

**Tests:** a truck of 4 m does not go under a bridge of 3.8 m; no toll means no toll; an area that is drawn is not entered; every reason that
is shown is true.

### [x] G3: Directions

**Files:** `lib/directions/{directions,directions_page,ways_view}.dart` **Features:** go-1, go-4, go-6, go-12, smart-10

**Tests:** all kinds of travel are seen in 400 ms offline; pulling the line keeps to the finger and gives a new way each 60 ms; "arrive by" over
midnight.

### [x] G4: Stops

**Files:** `rust/core/src/route/order.rs`, `lib/directions/stops_view.dart` **Features:** go-3

**Tests:** 25 stops in under 1 s, within 3 percent of the best known order of 20 sets; stops that are held stay.

### [ ] G5: Send it to another device

**State, 25 December 2026:** not started.

**Files:** `lib/directions/send.dart` **Needs:** C1 **Features:** go-13

### [ ] G6: Next place

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/G.md` says what is missing.

**Files:** `lib/core/learn.dart`, `lib/core/next.dart` **Features:** smart-8, drive-15, system-4

**Tests:** three weeks of made up days: right in 8 of 10; never at a place the person deleted; forgets everything on one tap.

### [x] G7: Files

**Files:** `rust/core/src/files/`, `lib/directions/files.dart` **Features:** go-14

**Tests:** GPX, KML, KMZ, GeoJSON, TCX and FIT there and back; 30 broken ones; a file of 200 MB.

# D: driving

### [ ] D1: Guidance

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/D.md` says what is missing.

**Files:** `rust/core/src/guide/`, `lib/guide/{guide_service,drive_page,car_page}.dart` **Features:** drive-1, drive-2, drive-3, drive-4,
drive-8, go-8, fast-5

**Tests:** 30 recorded and made up drives played at 20 times the speed, with every word that must be said and when; the page closed, the phone
locked, the app killed; a wrong turn gives the new way in 1 s; lanes are right at 40 corners.

### [x] D2: Matching

**Files:** `rust/core/src/match/` **Features:** drive-5

**Tests:** 20 tracks with noise, tunnels, parallel streets and stops: on the right street 98 of 100 times.

### [ ] D3: Voices

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/D.md` says what is missing.

**Files:** `lib/guide/voice.dart`, `assets/talk/` **Features:** drive-6, drive-7, local-3

**Tests:** 24 languages have every sentence; numbers and street names are said rightly; music gets quieter and comes back.

### [ ] D4: Around the drive

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/D.md` says what is missing.

**Files:** `lib/guide/{parked,parking,pause,rain,recorder,traffic}.dart` **Features:** drive-10, drive-11, drive-13, drive-14, drive-16, drive-17

### [ ] D5: Android Auto and convoy

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/D.md` says what is missing.

**Files:** `android/app/src/main/kotlin/…/car/`, `ios/Runner/CarPlay/`, `lib/guide/convoy.dart` **Needs:** C1 **Features:** drive-9, drive-12

# U: make the first six perfect

Nothing new is built here. It ends when the map, search, a place, directions and guidance are as good as the best map apps.

### [ ] U1: The ten everyday jobs

**State, 25 December 2026:** not started.

**Files:** `integration_test/everyday_test.dart` All ten jobs of `spec.md`, on Android and iOS machines, with the taps counted and films kept.

### [ ] U2: Beside the pictures

**State, 25 December 2026:** not started.

Every page so far beside its prototype picture. Then once more with a real eye: spacing, words, motion, both hands, one hand. Write
what was changed in `progress/U.md`.

### [ ] U3: The numbers

**State, 25 December 2026:** not started.

**Files:** `integration_test/speed_test.dart`, `tool/speed.dart` All numbers of `spec.md`, kept with each build, compared with the last.

### [ ] U4: A bad day

**State, 25 December 2026:** not started.

A test that uses the app with no network, a slow one, a full disk, no permission, low battery, large text, and 20 minutes of random touches.
No crash, no stuck page, no blank page.

# W: walking

### [ ] W1: Kinds of walks

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/W.md` says what is missing.

**Files:** `rust/core/src/route/walk.rs`, `lib/walk/` **Features:** walk-1, walk-2, walk-3, walk-4, walk-5, walk-6, walk-8, walk-9, walk-11, safe-6

**Tests:** at 15:00 in June the shady way has more shade than the short one, by the shadows of M3; round trips are within 10 percent of the
minutes asked for and differ each time; no stairs means none.

### [ ] W2: Stories and the camera

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/W.md` says what is missing.

**Files:** `lib/walk/{guide_page,camera_page}.dart` **Features:** walk-7, walk-10, safe-5

# B: cycling

### [ ] B1: Ways, heights, sensors

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/B.md` says what is missing.

**Files:** `rust/core/src/route/bike.rs`, `lib/bike/` **Features:** bike-1, bike-2, bike-3, bike-4, bike-5, bike-6, bike-7

**Tests:** the climb of ten known rides within 8 percent; a made up heart rate strap; the FIT file opens in another reader.

# T: metro, bus and train

### [ ] T1: Timetables

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/T.md` says what is missing.

**Files:** `rust/core/src/transit/`, `lib/transit/sources.dart` **Features:** transit-1, transit-5, transit-7, transit-11

**Tests:** the GTFS of Delhi Metro: 100 trips; the last train; a day with another timetable; walking changes; Transitous answers recorded in five
cities.

### [ ] T2: Pages

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/T.md` says what is missing.

**Files:** `lib/transit/` **Features:** transit-2, transit-3, transit-4, transit-6, transit-8, transit-9, transit-10

**Tests:** the wake before a stop comes with the screen off, in a tunnel by time, and never late in 50 played rides.

# V: fuel and charging

### [ ] V1: All of it

**State, 25 December 2026:** built, not wholly done or checked. `docs/progress/V.md` says what is missing.

**Files:** `lib/vehicle/`, `rust/core/src/route/charge.rs` **Features:** vehicle-1, vehicle-2, vehicle-3, vehicle-5, vehicle-6

**Tests:** a trip of 600 km never goes under the lowest charge that was set, with cold and climb; the use worked out from five fills.

# L: saved places

### [ ] L1: Lists

**State, 25 December 2026:** not started.

**Files:** `lib/saved/` **Features:** saved-1, saved-3, saved-6, saved-7, saved-8, saved-9

### [ ] L2: From other apps

**State, 25 December 2026:** not started. Readers for track files are in the core, `docs/progress/G-files.md`.

**Files:** `lib/saved/import/` **Features:** saved-2, diary-7

**Tests:** real shapes of Google Takeout (lists, stars, reviews, timeline from the phone), Apple, Organic Maps, OsmAnd and Maps.me; twice the same file
adds nothing.

### [ ] L3: Reminders and shared lists

**State, 25 December 2026:** not started.

**Files:** `lib/saved/{remind,shared}.dart` **Needs:** C1 **Features:** saved-4, saved-5

# J: trips

### [ ] J1: Planning

**State, 25 December 2026:** not started.

**Files:** `lib/trips/`, `rust/core/src/route/day.rs` **Features:** trips-1, trips-2, trips-3, trips-9, trips-10

**Tests:** a day that is proposed is possible: open on arrival, no hurry, back in time.

### [ ] J2: Bookings, money, packing

**State, 25 December 2026:** not started.

**Files:** `lib/trips/{bookings,money,packing}.dart` **Features:** trips-4, trips-5, trips-6

### [ ] J3: Film and book

**State, 25 December 2026:** not started.

**Files:** `lib/trips/{film,book}.dart` **Features:** trips-7, trips-8

# Y: diary

### [ ] Y1: Recording and pages

**State, 25 December 2026:** built, `docs/progress/Y.md`.

**Files:** `lib/diary/`, `rust/core/src/visits.rs` **Features:** diary-1, diary-2, diary-3, diary-4, diary-5, diary-6, diary-8, diary-9, private-5

- [ ] Off until the person switches it on, with one honest sentence about what it keeps and where.

**Tests:** a week of made up days gives the right places and ways; under 1 percent battery an hour; what is forgotten is gone from the file on
disk.

# C: together

### [ ] C1: The link between devices

**State, 25 December 2026:** not started.

**Files:** `lib/core/link/`, `web/live/` **Features:** system-7, pc-7

**Tests:** two apps in one Wi-Fi without internet; two behind routers that block direct ways; a relay that lies, repeats or goes away; nobody
without the key reads anything.

### [ ] C2: Sharing where I am

**State, 25 December 2026:** not started.

**Files:** `lib/together/live.dart` **Features:** together-1, together-2, together-4, together-5, together-6, safe-1

**Tests:** it ends by itself at its time, also when the app was killed; both sides always see that it is on.

### [ ] C3: Meet in the middle

**State, 25 December 2026:** not started.

**Files:** `lib/together/middle.dart` **Features:** together-3

### [ ] C4: The same data on all devices

**State, 25 December 2026:** not started.

**Files:** `lib/core/link/join.dart`, `lib/system/backup.dart` **Features:** system-8

**Tests:** 1,000 random changes on three devices that meet now and then end the same on all; a backup from one system opens on all others.

# H: outdoors

### [ ] H1: Trails, heights, tracks

**State, 25 December 2026:** only the engine in Rust is there, no page. `docs/progress/H.md`.

**Files:** `lib/outdoor/` **Features:** outdoor-1, outdoor-2, outdoor-3, outdoor-5, outdoor-6, outdoor-7, outdoor-8, outdoor-9, outdoor-11

### [ ] H2: Peaks and SOS

**State, 25 December 2026:** only the engine in Rust is there, no page. `docs/progress/H.md`.

**Files:** `lib/outdoor/{peaks,sos}.dart`, `rust/core/src/view.rs` **Features:** outdoor-4, outdoor-10

**Tests:** the peaks seen from ten known places, with the curve of the earth; the SOS card opens in one tap from the lock screen's shortcut and
works with nothing saved.

# A: sky and air

### [ ] A1: All of it

**State, 25 December 2026:** only the engine in Rust is there, no page. `docs/progress/M.md`.

**Files:** `lib/sky/` **Features:** sky-1, sky-2, sky-3, sky-5, sky-6, sky-7, sky-8, sky-9, sky-10

**Tests:** recorded answers of each service, also broken ones; each page says how old its data is.

# X: tools

### [ ] X1: Measure, reach, compare

**State, 25 December 2026:** not started.

**Files:** `lib/tools/` **Features:** tools-1, tools-2, tools-3, tools-4, tools-5, tools-6, tools-7, tools-8, tools-9, tools-10, tools-11, tools-12, tools-13

**Tests:** areas and distances against known ones; reach by walk, cycle and car in under 300 ms; every tool leaves the map as it found it.

# K: make something

### [ ] K1: Posters, looks, runs, models

**State, 25 December 2026:** only the engine in Rust is there, no page. `docs/progress/H.md`.

**Files:** `lib/make/` **Features:** make-1, make-2, make-3, make-4, make-5, make-6, make-7

**Tests:** a poster of 10,000 px without running out of memory; the heart is a heart (its shape is within 12 percent of the line); the 3D file is
closed and prints.

# N: made for here

### [ ] N1: All of it

**State, 25 December 2026:** not started.

**Files:** `lib/local/`, `assets/local/` **Features:** local-1, local-2, local-5, local-6, local-7, local-8

# E: fix the map, safety, access

### [ ] E1: Fix the map

**State, 25 December 2026:** not started.

**Files:** `lib/fix/` **Features:** fix-1, fix-2, fix-3, fix-4, fix-5, fix-6

**Tests:** against the OpenStreetMap test server only; what was changed is shown in plain words before it is sent; nothing is sent twice.

### [ ] E2: Safety and access

**State, 25 December 2026:** not started.

**Files:** `lib/safe/` **Features:** safe-2, safe-3, safe-4

**Tests:** all ten everyday jobs with a screen reader and closed eyes.

# Q: on the computer

### [ ] Q1: The desk

**State, 25 December 2026:** not started.

**Files:** `lib/desk/` **Features:** pc-2, pc-3, pc-4, pc-5, pc-6

**Tests:** every page and tool with keys alone; 10,000 addresses pasted.

# Z: the system, and little surprises

### [ ] Z1: Widgets, lock screen, watch, sharing

**State, 25 December 2026:** not started.

**Files:** `lib/system/`, `android/`, `ios/`, `wear/` **Features:** system-1, system-2, system-3, system-5, system-6

### [ ] Z2: Little surprises

**State, 25 December 2026:** not started.

**Files:** `lib/fun/` **Features:** fun-1, fun-2, fun-3, fun-4, fun-5, fun-6, fun-7, fun-8, fun-9

**Tests:** the card never comes in guidance, never twice for one thing, and at most every third day.

# R: release

### [ ] R1: Languages

**State, 25 December 2026:** not started.

25 languages for the app, at least: English, Hindi, Punjabi, Bengali, Tamil, Telugu, Marathi, Gujarati, Urdu, Spanish, French, German,
Portuguese, Italian, Dutch, Polish, Turkish, Arabic, Russian, Ukrainian, Indonesian, Vietnamese, Thai, Japanese, Chinese. Right to left
is seen on every page.

### [ ] R2: Everything once more

**State, 25 December 2026:** not started.

- [ ] Go through `features.md` from top to bottom in the real app. For each number: do what its first sentence says. Tick it only then.
- [ ] No dead button, no placeholder, no "TODO" in the code. `tool/dead.dart` taps every control on every page and finds what does
      nothing.
- [ ] All numbers of `spec.md`, all sources with their credit, "Only offline" with no connection at all, watched from outside.

### [ ] R3: README, changelog, notices

**State, 25 December 2026:** not started.

As in `AGENTS.md`, with current pictures. `NOTICE.md` has every licence. The app's About page shows the same.

### [ ] R4: One draft release

**State, 25 December 2026:** not started.

- [ ] Version 1.0.0. All checks and builds green on one commit. The draft release `v1.0.0` has: APKs, the IPA, the Windows installer, the
      DMG, the AppImage, the deb, checksums, and notes in plain words. The world files are up to date.
- [ ] Install each file on a clean machine of its system in CI and do the ten everyday jobs.
