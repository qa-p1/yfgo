# Handoff of yfgo

What the next person who works on yfgo must know. State of 26 December 2026.

All 272 features of `docs/features.md` are built and ticked. A tick means: seen in the running app on Linux, or in its tests. Nothing of it was
opened on a phone, a Mac or a Windows computer by its makers, so `docs/device-tests.md` has the exact steps for what needs a device.

## Read in this order

1. `AGENTS.md`: the rules.
2. `docs/progress/start.md`: how the app is put together, with the names as they are in the code. Read it before writing a page.
3. `docs/architecture.md`, then `docs/progress/<letter>.md` for the part you change. `docs/findings.md`: what outside things turned out to be like.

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

The list is at the end of `AGENTS.md`. On GitHub:

- **`test.yml`:** all checks and tests, and six rounds of random presses on every page, each in another world, such as one without internet.
- **`build.yml`:** by hand. `only` picks one system. With `release` it makes or updates a draft, and never publishes it. From main that is the
  draft of the version in `pubspec.yaml` with `docs/notes/<version>.md`. From another branch it is one of its own with `docs/notes/try.md`. When GitHub has no free Mac, `mac` takes another
  kind. The key that signs the Android files lies in the secrets of the repository.
- **`hosts.yml`:** by hand. Asks every open service one question with the code of the app, because the answers in the tests are recorded.
- **`world.yml`:** see below. **`pages.yml`:** the page that opens links to places in a browser. It needs Settings, Pages, source "GitHub Actions" once.

## Known gaps

- **Languages.** The main pages speak 25 languages (`tool/main_words.txt`, then `python3 tool/main_words.py`). Small print is in English, and the page for the language
  says so. The words and the spoken sentences were written by one hand and not read by people who speak them.
- **iPhone.** No widgets, no Live Activity and no app for the watch: each wants a second program, which an app that is not from the store cannot
  bring. Turns go to the watch as notices.
- **Reading words in a picture** works on phones only, and not in Devanagari.
- **Live traffic** needs the free key of a person. Without it the app says that it knows no traffic.
- **`flutter_blue_plus`** is free only for persons and for those who earn nothing with it, see `docs/findings.md`.
- **The price of a toll** is not known to the app.

## World files

- Release `world` has only `world.json`, the list the app reads. Release `world-202612` has the files: 166 assets, 158 GB. Map 140.6 GB
  (planet of 24 December 2026), routes 10.1 GB, 146 million places 6.7 GB, lanes and limits 104 MB. Both are public prereleases. Made by run
  51705491381, all 79 jobs green.
- **`world.yml` runs by itself on the 2nd of each month at 03:17 UTC.** The first time is 2 January 2027. It makes a new release `world-YYYYMM`, writes
  `world.json` last, and keeps the newest two. It takes about two hours and loads the planet once. To stop it, remove `schedule:` from the file
  or switch the workflow off on GitHub.
- A run that stopped goes on with what is in the release already: start it by hand with the `tag`.
- The small world in the app (`assets/world-small`, 25.6 MB) is made by `yfgo-world shrink`.
- `assets/world.start` and `assets/world.places` belong to the newest world files: `python3 tool/world_start.py` makes them again. With old ones
  the app works, only the first piece takes longer.
- Speed from GitHub against OpenFreeMap was measured on machines in the US, see `docs/findings.md`. Not from India. `far.yml` compares the first
  look at far cities with that of an older commit, over a line that is made slow.
