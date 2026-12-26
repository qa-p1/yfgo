# O: regions and the packs (also F5, F7)

## F5 tiles, commit 6bfffe0

- `tiles.rs` reads and writes PMTiles, many files as one map, and `mvt.rs` reads and writes vector pieces.
- Tests: headers and lists against a real file, damaged files, and a map cut from another and read back.
- Next: a file that is open is mapped into memory. Windows does not let anybody write over it, so a new region goes into a new file.

## O1 shapes, and the map part of O2 and O4, commits 6167ffa, 454ec0f, 8c7ae16

- `area/shape.rs` has any shape: circle, square, drawn line, border, way with a width, and lists of them. `area/write.rs` loads a
  region, stops at any byte and goes on, and asks only for pieces that changed when a region is made new.
- A map cut here passes `pmtiles verify` of the go-pmtiles program.
- Next: the core never loads by itself. It says which bytes it wants, Dart gets them and gives them back.
- Not measured: how long the size of a whole country takes on a phone.

## O2 the index of a region, commit 1dcc683

- `pack/` joins the places of the map with the places of the world files, each place once, and writes one search index.
- With 200 pairs of central Delhi sorted by hand, 193 of the same places were found and at most 1 of 200 different ones was joined.
  The 7 others show twice.
- Measured on the shared test machine: central Delhi, 2,807 places and streets, 54 ms. São Paulo, 859,000, 10.5 s and 210 MB at
  most, of which 25 MB is the map file itself. 1.7 million, 18 to 23 s and about 345 MB.
- The plan wants 1 million places with under 200 MB. This is a little more than that, by these numbers.
- Next: without `world.json` the map alone still gives an index, but without hours and phone numbers. The map pieces do not have
  them. Only the world files do.

## F7 the world files, commit b0e8c79

- `rust/world` makes them and `.github/workflows/world.yml` runs it each month and by hand. It keeps the newest two releases.
- Tested with a local server that breaks off, and with one that answers like the GitHub API. Against real data: the planet file on
  AWS (96.46 GB) was opened, its parts found in 25 s, 300 MB of lines read in 6 s and of points in 4.6 s, and one real Overture
  file with 5.69 million places read in 13 s.
- It has run in full since, see below.
- Protomaps, brouter.de and QRank could not be reached from this machine, so those three steps ran only against the local server.
- Places that lie on both sides of a whole degree are not compared with each other, so a few there can show twice.

## O1 to O5 in the app, streaming, last commit b9c46fd

- `world/online.dart`: pieces come from the regions, then from the 512 MB store, then from the quicker one of our own world files (by byte ranges)
  and OpenFreeMap, whose pieces `core/src/omt.rs` turns into ours. The second source is asked too when the first one is late. What nobody looks at
  any more is taken back. See "The first look at a far city" in `docs/findings.md`.
- `world/auto.dart`: when streaming is slow (docs/findings.md says when), the connection costs nothing and the location is known, an area of 25 km
  around the person is loaded quietly. One line with a switch and its size in Offline maps.
- `world/maker.dart` makes a region in the order map, places, routes, times, heights, stories, photos, satellite, and goes on after a stop.
  `world/download.dart` runs them, also in the background. `world/update.dart` loads only what changed. `world/hand.dart` gives a region to another
  device over Wi-Fi. `world/keep.dart` asks once before a trip.
- Real run with release `world-202612`: 5 km of Delhi, map 4.2 MB in 3.5 s, places from the map 0.7 MB in 0.16 s, routes 2.9 MB in 2.3 s.
- For the trips: `keep.dart` reads rows of table `trips` with `name`, `start`, `end` (Unix seconds) and `stops` ([[lon, lat], ...]).
- Gaps: downloads in the background, the night work and giving a region by Wi-Fi were not tried on phones.

## F7 the world files, run for real, commit 28e8ee9 and after

- `world.yml` run 51705491381 on work/search ended well: map, routes, places, limits and `world.json` in the release `world`.
- Tests in `rust/world/tests/world.rs` for the two faults of the first run: a place on the edge of a degree, and a writer that gives up.
- `yfgo-world shrink` makes the small world fit. `assets/world-small` has 25.6 MB.
- Seen in the app with nothing saved: the map streams from the release, and search finds places around after some seconds.

## Speed, measured on 25 December 2026 on four cores

- From the start of the program to the first frame: 0.08 s. A second start shows the whole map in less than 0.7 s, without a question to the
  net. On an empty device with internet the map is complete after 2 to 3 seconds.
- A frame takes 0.4 ms of the app while the map moves, 0.9 ms while the sheet moves. A map that stands still draws nothing.
- Guidance draws 30 pictures of the map a second on straight stretches (`MapHands.rate`), 60 in the last seconds before a turn.
- The index of the places of an area is made on all cores (`rust/core/src/many.rs`): Paris, 600 000 places, 6.1 s before and 2.8 s now. Berlin
  2.1 s and 1.2 s.
- `YFGO_TIMES=1` writes the steps of the start, and `tool/smooth.sh` measures the frames.
