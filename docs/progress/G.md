# Progress of G

What was done in "getting there", what was measured, and what the next person must know. This file covers the Rust side. The
pages and the garage are not in it.

## G1: Ways (Rust)

- **Where:** `rust/core/src/route/`. `Roads` in `mod.rs`, the files in `file.rs`, `pack.rs` and `plain.rs`, the search in `find.rs`,
  everything the app shows of a way in `finish.rs`.
- **Tests:** `cargo test -p yfgo-core route` gives 62 passed. The tests of the reference moved to `route/tests/delhi.rs` and run on
  its real cells of Delhi.
- **Is it the best way?** On 12 made up towns with one way streets, forbidden turns and signals, 108 trips cost the same as the
  best one that a search over every street finds. On the made up country four trips of 128 to 357 km take exactly the seconds of the
  very best way, though small streets are left out in the middle of long drives.
- **Not done:** the comparison of 200 trips with Valhalla or OSRM. No such server can be reached from this machine, and nothing
  was recorded. Whoever has one should run it. In Delhi, 6.9 km from Connaught Place to Humayun's Tomb by car takes 18.9 minutes here;
  `findings.md` has 26 from Valhalla.
- **Measured** on this machine (4 shared cores, release build). Delhi, real data, 7 km, first time, three ways with names of turns:
  11 to 56 ms. A made up country of 1,200 by 250 km with 2 million streets (`cargo test --release country -- --ignored --nocapture`),
  car, first time: 12 km 2 to 5 ms, 54 km 24 ms, 305 km 90 ms, 1,150 km 300 ms. The same from plain `.rd5` files: 677 ms and
  2 s. Bicycle, 305 km: 417 ms. A new way after a wrong turn: under 250 ms. No phone was tried. The made up country has fewer
  streets for each square kilometre than a real city.
- **Files with 32 cells for a degree** are what BRouter makes now. Both 32 and 80 are read and written.
- **`routes.rd5s`** holds the cells of a region byte for byte, and the large streets once more in coarse cells, about a sixth more.
  Without that copy a drive over a country still works, only slower. `Packing` makes the file without asking for
  anything itself: it says which byte ranges it `wants`, takes them with `give`, and `finish` writes. `pack_routes` does it in one call.
- **Damaged files** never stop the others. A damaged cell counts as empty land, and only if no way is found the error is
  `broken` and not `nothing`.
- **Names, schools, streets of the map** come from `route/map.rs`: `FromMap` reads the saved `map.pmtiles`. In the bridge that is
  `YfRoads.useMap(files, language)`; without that call no turn has a street name. Tested on the real piece of Connaught Place: a
  drive without any route file is 1,965 m and with one 1,966 m. A piece is read in under 1 ms.
- **Lanes are not in the map pieces**, and neither are towns on signs nor limits of height, width and weight. The code for them works
  and is tested with made up data, but in the app `lanes` stays empty until a source for `turn:lanes` is there. The page must hide
  the row of lanes then, and must not say that a height was checked.
- **Bridge:** `rust/bridge/src/api/{route,guide,transit}.rs`. Checked in a copy with generated code, from Dart through the real
  library: pack a region, find ways, follow one until it arrives, save, resume, stop, reach, heart, order, timetables.
- **Memory:** more than 600,000 streets are let go before the next question.

## G2: Wishes and vehicles (Rust)

- **Where:** `route/cost.rs`, reasons in `route/mod.rs`.
- **Tests:** `made.rs`: a truck of 4 m goes around a bridge of 3.8 m, weight, width and length too; toll, motorway, ferry, tunnel and
  unpaved are not on the way when avoided; a drawn area is not entered; every reason is checked against the numbers.
- **BRouter's files have no height, width or weight limits.** They come only from `Signs`. Without them a truck is kept off by `hgv`
  tags alone, and the app must say that limits are not known.
- **Tolls, motorways, ferries and tunnels** are closed when avoided: if nothing else is left the answer is `nothing`, and the page
  can offer the way with them. Unpaved and steep streets are only made dear.
- **What a toll costs is not in the data.** `Toll::Unknown` says so, unless a price for a kilometre is given.

## G4: Stops (Rust)

- **Where:** `route/order.rs`. Exact up to 12 stops that may move, above that a search with swaps and kicks.
- **Tests:** against every possible order on 24 sets with held stops; 25 stops on 20 sets with a known best order, all within 3 percent;
  three sets of 16 against the exact answer. All of them together take under 2 s in a test build.

## G6: Next place

- **Where:** `lib/core/next.dart` (the guess, no widgets), `lib/directions/next_card.dart` (chip, card and `/go`), `android/.../xml/shortcuts.xml`,
  `ios/Runner/Shortcuts.swift`.
- **The guess** looks at the trips of the last weeks at the same hour and kind of day, and at how near one already is. A card needs a
  habit. The chip needs only that home is known. With nothing known the chip asks for home.
- **The card** stands first on the start page: "Home in 9 min", when one is there, and how often it was so before. The X puts it away for
  twelve hours, and "Never this place" forgets the trips to that place and never guesses it again.
- **Your roads (drive-15):** guidance writes the time of each street by hour and kind of day, and every search for a way uses it. The
  code is `Learn.learnStreets` and `Learn.streets`, tested in `test/guide`.
- **Shortcuts:** a long press on the Android icon has home, the car, what leaves near, and search. On the iPhone five App Intents (from
  iOS 16) for Siri and the Shortcuts app. All of them open `yfgo://home`, `work`, `parked`, `departures`, `record` or `search`.
- **Tests:** `test/core/next_test.dart` 5, `test/directions/next_test.dart` 4, `test/core/opened_test.dart`.
- **Gaps:** the names of the shortcuts are English only. Neither the shortcuts nor Siri were tried on a device, see
  `docs/device-tests.md`.

## The world file `limits`: lanes, towns on signs, low bridges

- **Where:** `rust/world/src/limits.rs` (command `yfgo-world limits`), a job of its own in `world.yml`, `Part.limits` in `lib/world`.
- **What it reads:** `turn:lanes`, `destination`, `maxheight`, `maxwidth`, `maxlength`, `maxweight` of all streets of the planet file of
  OpenStreetMap, and bars over a road that are single points. It writes `limits.000` and `limits.list`, by squares of a quarter degree.
- **In the app** the squares of a region come with "Ways", as `limits.yfl`, and also for areas that are loaded only for one way. A world
  list without them still works: then there are no lanes, and the garage says that heights are not known.
- **Tests:** `lanes_towns_and_limits_come_out_of_the_planet` with a small made planet, also as part of `a_whole_month`; in Dart the region
  tests load it from the little world.
- **Not run:** the workflow with the real planet. The memory of that run is a guess: 16 bytes for each of about 60 million points.

## G2, G3, G4: Directions, wishes and stops (pages)

- **Pages:** `/directions` (the choices, the ways, steps, heights, cost), `/directions/avoid`, `/when`, `/stops`, `/fare`, `/files`, and the
  garage in `lib/vehicle`. `DirectionsAsk` opens them, `go: true` sets off at once.
- **Kinds of travel** are all worked out side by side and shown as they come. Up to three ways of a kind, each with one reason that is
  checked against the numbers. The line follows the finger, and where it is let go becomes a silent stop.
- **Without a saved region** the streets around the way come from the world files. When that takes more than five seconds an open router
  answers (Valhalla of FOSSGIS), and the page says who. "Only offline" never asks.
- **Time to leave:** by the timetable or the way, and a notice before it with the minutes that one is usually late.
- **Up to 25 stops** by the core's order, with stops that are held. Files of six kinds in and out.
- **Tests:** `test/directions` 32. All kinds of travel in the test region stand there in less than 400 ms, and each pull in less than 60 ms.
- **Gaps:** go-9 takes you to the side of the street and to the numbered exit of a metro station, but not yet to the best gate of a large
  park or hospital. What a toll costs is not in the open data: the page says the price of the fuel "and toll".
