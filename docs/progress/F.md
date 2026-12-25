# Progress of F

## F1 project and builds

- Flutter project for five systems, Rust workspace `rust/{core,bridge,world}`, icons from `tool/icons.py`, `tool/check_imports.dart`.
- `test.yml` runs every check of `AGENTS.md`. `build.yml` makes three APKs, the unsigned IPA, the Windows installer and a zip, the DMG, the
  AppImage and the deb. With `release` it makes or updates the draft release; that job has never run.
- **Not done:** nothing opens the app on the five systems in CI, so there are no pictures from there.

## F2 client, database, settings, words

- `core/net/client.dart`, `core/db/`, `core/settings.dart`, `core/words/`. Words are JSON per language with the English text as the key
  (`assets/words/<language>.json`), and not `en.arb`: no generated code, and the text stays readable where it is used.
- **Not done:** the page "Who it talked to" (private-1) and the settings pages. The client counts and has the list.

## F3 bridge and test region

- `test/region/delhi`: map, routes, places, heights, times. Made from the data of the prototype by
  `cargo run --example test_region` (in `rust/core/examples`) and `tool/test_times.py`. There is no `tool/test_region.dart`.
- `YFGO_FAKE=1` runs the app on it.

## F4 shell, sheet, pages

- `app_shell.dart`, `router.dart`, `core/sheet/`. Tests: `test/core/sheet_test.dart` (the nine of the reference).
- **Not done:** the test that walks all routes and closes the keyboard on each; a film of the sheet on a phone. Saved, Trips and You in the bar
  have no page yet.

## F5 map

- `lib/map/yf_map.dart`, `hands.dart`, `tiles.dart`, `style.dart`, `signs.dart`. Letters of Bricolage are SDF files in `assets/letters` made by
  `tool/letters.py`; other scripts are Noto fonts in `assets/fonts`, because they must be shaped. MapLibre breaks lines only in letters that come
  as SDF files, so do not turn Bricolage into a fallback font again.

## F6 picture tests

- Not made. `tool/try.sh` takes pictures of the real app; they were put beside `prototype/screens` by eye.

## F7 world files

- In `O.md`.
