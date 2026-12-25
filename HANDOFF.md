# Handoff of yfgo

State of 25 December 2026, 04:35 UTC, when the build was stopped on the wish of the owner. Of 272 features 86 are finished, 69 are built in part
or not checked, and 117 are not started. Search, places, directions, guidance and offline maps are there and tested by machine. There is no
release `v1.0.0`, not even a draft.

**Start from `main`.** It holds everything. The branches `work/ways` and `work/search` are fully in it and are only kept as history.

## Read in this order

1. `PROMPT.md` and `AGENTS.md`: what is wanted, and the rules.
2. `docs/progress/start.md`: how the app is put together, with the names as they are in the code. Read it before writing a page.
3. This file, then `docs/plan.md` (tasks) and `docs/features.md` (272 features). A tick there means its builder checked it as wholly true, on Linux and in tests, never on a phone.
4. `docs/progress/<letter>.md`: what each task has, its numbers and its gaps. `docs/findings.md`: what outside things turned out to be like.

What the owner said on top of the prompt: the prompt is the bar and not the prototype; nothing may be broken or crash; map data on GitHub is
fine as long as it does not slow the app; stream first, and when that is slow load the area around the person by itself without spoiling the
experience.

## Set up

- Flutter 3.50.4 and stable Rust. Linux also: `libgtk-3-dev ninja-build clang cmake pkg-config liblzma-dev libvulkan-dev libunwind-dev
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libsqlite3-dev`. For pictures without a screen: `xvfb imagemagick xdotool
  mesa-vulkan-drivers`.
- `flutter pub get`, then `cargo build --manifest-path rust/Cargo.toml -p rust_lib_yfgo`. The Dart tests open that library.
- The checks are at the end of `AGENTS.md`. `flutter test` needs the library built from the same code.
- Run it: `flutter run -d linux`. With the test region of Delhi and no internet:
  `YFGO_FAKE=1 YFGO_AT=28.6315,77.2167 YFGO_DIR=/tmp/yfgo flutter run -d linux`.
- Pictures: `flutter build linux --debug`, then `tool/try.sh OUT.png 390x844 6`. `CLICKS`, `YFGO_ROUTE`, `YFGO_AT` and `YFGO_DRIVE=file.gpx` are
  explained in `start.md`. `YFGO_FAKE=` (empty) uses the real world files.
- After a change in `rust/bridge/src/api`: `flutter_rust_bridge_codegen generate --no-dart-fix` (2.13.0). Do not use its `integrate`, it writes
  into `packages/yf_kit`.
- Dart, Rust and pictures together need about 20 GB of disk for each checkout.

## Checks

All checks of `AGENTS.md` were run at commit `27278fe`, the last one that changed code of the app, on Linux, and pass:

- `dart format`, `flutter analyze` (no error or warning, 18 hints), the check of `yf_kit`, `check_imports.dart`
- `flutter test`: 244 passed
- `cargo fmt`, `cargo clippy`, `cargo test`: 324 passed, 6 ignored (long measurements)
- `flutter build linux --debug`

On GitHub nothing ran at that commit: its runs were cancelled when the work was stopped. Last runs there:

- `test.yml` green at `7160694`. At `1dea7a7` the Dart job failed; `4217983`, `dcf3061` and `27278fe` are the fixes, and only the local run above
  shows that they work. Start `test.yml` once to be sure.
- `build.yml` green for all five systems at `6be7c7b`, run 51706243424. Its files can be loaded from that run until 25 March 2027. At `1dea7a7`
  Android, Windows and Linux were green, iOS and macOS were cancelled.
- The commits of the handoff itself carry `[skip ci]`.

## Built

- **Foundation (F):** five projects, bridge, sheet, map engine, client, database, settings, icons, CI.
- **Map (M), search (S), place (P), offline (O):** all pages, streaming, regions, the area around you by itself.
- **Directions (G), guidance (D), walking (W), cycling (B), transit (T), vehicles (V):** all pages, Android Auto, CarPlay behind a switch.
- **In Rust, tested, with no page yet:** visits and fog (diary), skyline and peaks, sky and prayer times, models to print, country sizes, codes,
  track files.

Finished features, 86, by their numbers in `docs/features.md`:

- map: 1, 2, 3, 4, 7, 8, 9, 10, 11, 12, 14, 15
- smart: 7, 8, 9, 10, 11, 12, 13, 14, 16
- fast: 4, 6
- find: 1, 5, 6, 7, 8, 9, 14, 15, 16
- place: 2, 3, 10, 11, 12, 13, 14
- go: 1, 2, 3, 4, 5, 7, 8, 11, 12, 14
- drive: 1, 3, 4, 5, 8, 13, 15
- walk: 1, 2, 3, 5, 6, 11
- bike: 1, 2, 3, 5
- transit: 3, 5, 6, 7
- vehicle: 2, 4, 5, 6
- offline: 1, 2, 3, 4, 6, 7, 9, 11
- sky: 4
- safe: 7
- private: 4, 6

### Pages are there, but the feature is not ticked

Either a part is missing (see the gaps in the progress file) or nobody checked its first sentence in the running app yet. Check these first:

- map: 5 (layers), 13 (time machine)
- smart: 1 (knows where you are), 2 (far away only if you mean it), 3 (look around another city), 4 (finishes your words), 5 (speaks the way you do), 6 (one row for a chain), 15 (addresses as people write them)
- find: 2 (typos are fine), 3 (ask in your own words), 4 (offline search), 10 (search by picture), 11 (any link opens here), 12 (every kind of coordinate), 13 (voice search)
- place: 5 (street view that is free)
- go: 6 (leave at, arrive by), 10 (any vehicle)
- drive: 6 (speak less), 7 (voices that sound human), 10 (where I parked), 11 (parking near the target), 16 (rain on the way), 17 (dash recorder)
- walk: 4 (no stairs), 7 (walking guide), 8 (just an arrow), 10 (look through the camera)
- bike: 4 (shared bikes), 6 (ride recorder), 7 (heart rate and power)
- transit: 2 (live departures), 4 (wake me before my stop), 10 (ticket in one place)
- vehicle: 1 (chargers), 3 (fuel prices)
- offline: 5 (updates itself), 8 (share a map nearby), 10 (only offline)
- together: 7 (send without internet)
- safe: 5 (hear what is around), 6 (step free)

Others of these groups that are not ticked and have no page of their own, partly built inside other pages:

- map: 6 (places inside buildings, not built); fast: 1, 2, 3, 5 (need numbers from phones); safe: 8 (large buttons, one hand)
- place: 1 (everything on one card), 4 (photos), 6 (reviews), 7 (story), 8 (read it to me), 9 (entrances, not built)
- go: 9 (the last metres), 13 (send to another device, not built)
- drive: 2 (lanes), 9 (Android Auto), 12 (convoy, not built), 14 (live traffic with your own key)
- walk: 9 (feel the way); transit: 1 (door to door), 8 (fares), 9 (trains far away), 11 (bike and metro)
- private: 1 (who it talked to, only the counting), 2 (no account), 3 (rounded place)

## Not started

117 features and most pages of the bottom bar.

These folders have only an empty `routes.dart`: `saved`, `trips`, `diary`, `together`, `outdoor`, `sky`, `make`, `local`, `fix`, `safe`, `desk`,
`system`, `fun`. By task:

- **C** link between devices, live sharing, meeting, same data everywhere: together-1 to 6, system-7, system-8, pc-7, safe-1. Also needed for
  **G5** (go-13), the convoy in **D5** (drive-12) and shared lists in **L3**.
- **L** saved places: saved-1 to 9, diary-7. **J** trips: trips-1 to 10. **Y** diary pages: diary-1 to 9, private-5.
- **H** outdoors: outdoor-1 to 11. **A** sky and air: sky-1 to 3 and 5 to 10. **X** tools: tools-1 to 13. **K** make: make-1 to 7.
- **N** made for here: local-1 to 8. **E** fix the map and safety: fix-1 to 6, safe-2 to 4. **Q** desk: pc-1 to 6.
- **Z** system and surprises: system-1 to 6, fun-1 to 9. Settings, "You", "All tools", "Everything it does", "Who it talked to", About.
- **F6** picture tests, **U1 to U4** polish, **R1** 25 languages, **R2** everything once more, **R3** README and `NOTICE.md`, **R4** the release.

The plan for the work that was next: one builder takes C, L, J, Y and what hangs on C, the other H, A, X, K, N, E, Q, Z. Then U and R together.

## Known faults and gaps

- **Dead controls.** Saved, Trips and You in the bottom bar and the rail, and "All tools" in the rail, have no page and show the start page. "Add this
  place to the map" at the end of a search leads to `/fix/add`, which does not exist either. Every other link to a missing page is hidden by
  `hasPage`.
- **English only.** `assets/words/en.json` is empty on purpose (English is the key). The other languages are missing. The spoken sentences are there
  in 26 languages, written by one hand and not read by people who speak them.
- **Floors inside buildings** (map-6), **entrances** (place-9), **sending by touch** (together-7) are not built. The best gate of a park
  or hospital (go-9) and the price of a toll are not known to the app.
- **Speed limits without a sign and camera laws** (`rust/core/src/guide/laws.rs`) were written from memory. Check them before a release.
- **Not measured:** time of a frame, battery and start on any phone; the 200 trips against Valhalla or OSRM; an index of a million places needs a
  little more than the 200 MB of the plan.
- **Reading words in a picture** works on phones only and not in Devanagari.
- **`flutter_blue_plus`** is free only for persons and for those who earn nothing with it, see `docs/findings.md`.
- **The key of the Android builds** is made once by `build.yml` and lives in the cache of GitHub Actions. GitHub clears caches that are not used for
  a week. A new key means that a newer build does not install over an older one. Put a key of your own into a secret before the release.
- **`tool/dead.dart`, `tool/pictures.dart`, `tool/words.dart`** of the plan are not written.

## Never tried on a real device

Nothing was. The app ran on Linux without a screen, and in widget tests. Android, iOS, macOS and Windows files were only built, never opened.
`docs/device-tests.md` has the exact steps for everything that needs a device.

These services were only asked through answers in `test/data/answers`, some written by hand after their documentation: Transitous, GBFS lists,
Photon, the open router of FOSSGIS, Open-Meteo, RainViewer, fuel prices, Open Charge Map, TomTom, Wikipedia, Commons, Panoramax, Mangrove,
OpenHistoricalMap, NASA, trail layers. `.github/workflows/hosts.yml` asks each of them one question with the code of the app. It has never run, because
a new workflow can be started by hand only when it is on `main`. Now it can.

## World files

- Release `world` has only `world.json`, the list the app reads. Release `world-202612` has the files: 166 assets, 158 GB. Map 140.6 GB
  (planet of 24 December 2026), routes 10.1 GB, 146 million places 6.7 GB, lanes and limits 104 MB. Both are public prereleases. Made by run
  51705491381, all 79 jobs green.
- **`world.yml` runs by itself on the 2nd of each month at 03:17 UTC.** The first time is 2 January 2027. It makes a new release `world-YYYYMM`, writes
  `world.json` last, and keeps the newest two. It takes about two hours and loads the planet once. To stop it, remove `schedule:` from the file
  or switch the workflow off on GitHub.
- A run that stopped goes on with what is in the release already: start it by hand with the `tag`.
- The small world in the app (`assets/world-small`, 25.6 MB) is made by `yfgo-world shrink`.
- Speed from GitHub against OpenFreeMap was measured on machines in the US, see `docs/findings.md`. Not from India.

## GitHub

- `test.yml` runs on every push to `main`. `build.yml` is by hand; `only` picks one system. With `release` it makes or updates the draft `v1.0.0` and
  never publishes it. That job has never run.
- Mac machines are scarce. Start iOS and macOS only when needed.
- Nothing of ours is running. Three runs were cancelled at the stop.
