# Working on yfgo

yfgo is a free, private map app that is as easy and smart as the best ones and works without internet. This file is the
rules. `docs/spec.md` says what matters and how good it must be, `docs/features.md` lists every feature,
`docs/architecture.md` how it is built, `docs/sources.md` where the data is from, `docs/design.md` how it looks, and
`docs/plan.md` the tasks in order.

## Rules that never bend

1. **Search, a place, directions, guidance come first.** Nothing may make these four slower, busier or harder to reach.
2. **Near before far.** No result from another city or country stands above a good one here. `docs/spec.md` has the rules.
3. **One sheet.** Every page over the map uses the sheet from `reference/sheet`. It follows the finger, rests only at its
   three places, never cuts a row in half, and never leaves a field behind the keyboard.
4. **Offline is a full app.** With a saved region and "Only offline" on, everything marked offline in `docs/features.md`
   works, and yfgo opens no connection at all. A test counts them.
5. **Free for everyone.** No paid service, no server of ours that must run, no paid developer account, no key that we must
   hold. A person may add their own key. Every library must allow free use in an MIT app. GPL code may not be copied or
   linked.
6. **Private.** No account, analytics, ads or crash upload. Places, trips and the diary never leave the person's devices
   unless they share them. Every request goes through one client that writes it into "Who it talked to".
7. **Never pretend.** No made up traffic, hours, ratings or prices. What is not known is said to be not known. An estimate is
   called an estimate. A fact can always be tapped to see its source and date.
8. **No dead buttons.** Every control works. A feature this device cannot do says why in one short sentence, or is hidden.
9. **Good guest.** Each open service gets what its terms ask: a name in the user agent, limits, caching, and the credit on
   screen. The planet map is loaded from our own monthly copy, not from the people who make it.
10. **One release.** Everything ships together, in one draft release. No 1.1, no "coming soon", no TODO, no reduced version
    of a feature. If one way does not work, use another that does.

## How to work

- Do tasks in plan order. Use the file paths and names the plan gives.
- Test first: write the test in the task, see it fail, make it pass.
- One commit per task, in Conventional Commits form (`feat: rank results by where you are`).
- Tick the task in the plan and its features in `docs/features.md`, and add to your file in `docs/progress/`: the task, the
  commit, the test output, the measured numbers, and anything the next person must know.
- If the plan is wrong about a fact (a library changed, a service refuses something), write what you saw in
  `docs/findings.md`, choose the closest working way inside the rules above, and go on.
- Do not add a dependency that is not in `docs/architecture.md` without a line in `docs/findings.md` saying why and naming
  its licence.

## Code

- Dart: `flutter_lints`, `dart format` at width 120. State is Riverpod 3 without code generation. Widgets read state and send
  intents. Logic lives in Rust or in plain Dart classes with tests.
- Rust does everything that touches map data: areas, tiles, search, routes, matching, geometry. `cargo fmt`,
  `cargo clippy -- -D warnings`. No `unwrap` or `expect` outside tests. Every `unsafe` block has a one-line `SAFETY:` comment.
- Nothing heavy runs on the thread that draws. A frame that takes longer than 8 ms in guidance or while the map moves is a bug.
- Every long job can be cancelled: a new letter in search cancels the old search.
- Errors reach the screen as an `AppFailure` with a code, a plain sentence and, where there is one, a fix button. Never show an
  exception's text.
- Log through `lib/core/log.dart` and the `log` crate. Never log a position, a search, a name of a place or a key.
- Colours, text styles, sizes, icons and components come from `packages/yf_kit`. No colour literals, font sizes or corner
  sizes in the app, except in `lib/map/looks/`. Never edit `packages/yf_kit`; its check fails if you do.
- Words on screen: short, plain, sentence case. A button says what it does. No names under the icons of the bottom bar.
- The keyboard is easy to close on every screen: a pull on the page, a tap outside and the return key all close it.

## Before every commit

```sh
dart format --set-exit-if-changed lib test tool
flutter analyze --no-fatal-infos
flutter test
dart run packages/yf_kit/tool/kit.dart check
dart run tool/check_imports.dart
cargo fmt --manifest-path rust/Cargo.toml --all --check
cargo clippy --manifest-path rust/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path rust/Cargo.toml
```

## What "done" means

A task is done when all of these are true:

- its tests exist and pass, and all checks above pass;
- everything in its "Done when" was seen to work in the real app, on a real device or a CI machine of that system;
- each feature number it names does exactly what `docs/features.md` says;
- a screen looks like its picture in `prototype/screens/` in light and dark, works at 320 px wide, sideways, and at 1.6 times
  text size, and every control has a label for screen readers and is at least 44 px;
- loading, empty, offline and error states exist, not only the happy one;
- nothing half-finished is visible in the app.

If a step needs a device you do not have, build it completely, test everything that can be tested without the device, and add
an exact step-by-step check to `docs/device-tests.md`. Then tick the box and go on. Never write that something was tried when
it was not.

## Docs

- No tables, in Markdown or HTML, and none faked with aligned text. Use a short list with a bold lead word.
- README order: icon 96 px, `# name`, one bold sentence, what it does, get it, how it works, privacy, build it, where things
  are, the yf series, licence. Pictures in it exist and are current.
- One `#` title, then a line that says what the document is for. Sentence case headings, short paragraphs, links that work.
- Plain and calm words. No hype, no emojis, no long dashes. App names are lowercase.
- `CHANGELOG.md`: newest first, `## <version>` headings, bullets.

## Handy

- `YFGO_FAKE=1 flutter run` runs the app on recorded answers and the Delhi test region, with no network.
- `YFGO_DIR=/some/folder` keeps all app data there, so two copies can run on one computer.
- `YFGO_AT=28.63165,77.21795` stands the app at a place. `YFGO_DRIVE=route.gpx` moves it along a file.
