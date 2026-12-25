# Progress of D

What was done for driving on the Rust side. The service, the voices and the pages are not in it.

## D2: Matching (Rust)

- **Where:** `rust/core/src/match/`, reached as `Roads::matched(track)`. In the crate the module is called `matching`.
- **Tests:** 20 tracks over real streets of Delhi by car, bicycle and on foot, with made up errors of 4 to 9 m that drift: 98.2 of 100
  positions are on the right street, and the length is within 6 percent. A jump of 200 m, 90 s at lights, a tunnel of 45 s and a street
  12 m beside it have tests of their own.
- **Not done:** tracks that were recorded on a real phone. There are none here.
- **The kind of travel** is guessed from the speeds. `matched_as` takes it when it is known.

## D1: Guidance (Rust)

- **Where:** `rust/core/src/guide/`, words in `assets/talk/<language>.json`, 26 languages (Korean is one more than the 25 of R1).
- **Tests:** `cargo test -p yfgo-core guide` gives 18 passed. 28 drives through real streets of Delhi by car, motorbike, bicycle and on
  foot, with made up errors of 3 m: every turn is told before it, none more than three times, never two sentences within two
  seconds. One drive is checked word by word with the second of each. A wrong turn is seen within 6 s, a killed app goes on with the
  same words, a tunnel of 2 km keeps within 90 m of the true place.
- **Not done:** recorded drives, and lanes at 40 real corners. There are no recordings and no lanes here. Lanes are read from text
  in the form of `turn:lanes` and tested with that.
- **The words were written by the same hand for all languages** and not read by people who speak them. Tests prove that no sentence
  and no gap in one is missing, not that it sounds right. A new language is one new file.
- **Use it like this:** `Guide::new(way, &talk)`, `set(Ways { units, level, country, alerts })`, `landmarks(...)`, then `at(fix)` for each
  position and `tick(when)` each second when none comes. When `off_way` is true, ask `Roads::again_at` and give it to `new_way`.
  Write `state()` down every few seconds and the way once; `resume` goes on from them.
- **Better on parallel streets:** give the street that matching found to `at_with`. A street beside the way is then noticed after 3
  positions, though it is only 12 m away.
- **Limits without a sign** come from a small list of 47 countries in `laws.rs`, the general numbers for cars, written from
  memory and not checked against a source here. They are marked `limit_is_usual`. Camera warnings are off in Switzerland, Cyprus, Germany,
  France and North Macedonia. Somebody should check both lists before the release.

## D5: Android Auto (drive-9)

- **Where:** `lib/guide/car_link.dart` (guidance to the car and back), `lib/guide/car_map.dart` (the map there), and in Kotlin
  `android/.../car/` with `CarLink`, `CarMap`, `Screens`, `Signs` and `YfgoCarService`.
- **What the car shows:** the map with the way in its own engine, the next turn with its sign, the turn after it, lanes where the data
  has them, arrival and what is left, and three buttons: quiet, where to, end. Without guidance the map and "Where to?": home, work,
  what was looked for last, and search by the keyboard or the microphone of the car. "Navigate to" of the assistant sets off at once.
- **One engine for the process** (`Engines.kt`): guidance, a record or a ride go on when the window is swiped away, and the car can start
  yfgo without a window. The window is `singleTask` now, because two windows cannot share an engine.
- **Tests:** `test/guide/car_test.dart` (3), and guidance with the screen off, when nothing is drawn, in `test/guide/drive_test.dart`.
- **Gaps:** nothing of this was seen in a car or in the desktop head unit, see `docs/device-tests.md`. Android Auto shows apps that do not
  come from its store only when "Unknown sources" is on. The friends of a convoy (drive-12) need the link between devices.

## D1, D3, D4: Pages of the drive

- **Guidance** (`/guide`): the next turn and the one after it, lanes, speed and limit, arrival below, nothing else. The camera is the
  engine's own and glides for a second to each position, so nothing is worked out for a frame. It is a service of the app and not of the
  page: it goes on under other pages, with the screen off, when the window is swiped away, and after the app was killed.
- **A wrong turn** has its new way in less than a second in the test region, tested with a drive that turns wrong.
- **Voice:** the system's, a natural one (Supertonic 3, one model of 128 MB for 17 languages with ten voices, loaded when asked for),
  sounds only, or silent. Three levels, and only alerts while music plays. The natural voice needs about 5 steps; with 3 it was not
  understood by a speech reader. A sentence that takes longer than 5 s is said by the system.
- **Car screen** (`/car`), mirrored too, **parked** (`/parked`) with floor, photo and meter, **parking** (`/parking`), **rain on the way**
  (`/rain`), a **break** after two hours at a nice place near the way, **recorder** (`/recorder`) and **camera** (`/guide/camera`) on phones.
- **Live traffic** only with your own TomTom key: colours on the roads as a layer, and minutes that jams add. Without it yfgo says that it
  knows no traffic.
- **Tests:** `test/guide` 25.
- **Gaps:** arrows in the camera use the compass and not ARKit or ARCore, so they shake a little. The price of a car park is there only when
  OpenStreetMap has it. The time of a frame was not measured on a phone.

## Inside buildings, 25 December 2026

- **Where:** `lib/place/inside.dart` (asks and reads), `inside_page.dart` (the card on a place and `/inside`).
- **The tiles** of the world files have no rooms, so the plan of one building is asked from Overpass when somebody opens a mall, a station, an airport, a
  museum, a hospital, a university or a market. The card is there only when at least three things inside are drawn.
- **Tried** with Berlin Central Station: 6 floors, 85 places. Many malls in India have nothing drawn yet.
- **Tests:** `test/place/inside_test.dart`.
