# Any shape, any size

A small Rust library that finds the pieces of one large PMTiles 3 map file inside any shape, says what they weigh, and
gives the byte ranges to ask for. It is tested and meant to be moved into `rust/core/src/area/` and extended there.

- **Measured** on the open planet map, `https://build.protomaps.com/20261224.pmtiles` (134 GB): Delhi with its suburbs is
  36.6 MB, Amritsar 2.2 MB, a hand drawn shape over south Delhi 15.5 MB. Each size was known after reading 1 MB of
  directories. Kept directories make the next answer immediate, which is what lets the size change while a finger draws.
- **Loading:** pieces that lie near each other are asked for together, 61 requests for all of Delhi.
- **Left to do in the app:** write the pieces into a new PMTiles file, pause and resume, and compare with the last map so
  that an update loads only what changed.

Try it: `cargo run --release --example size -- <file or https address> 77.1,28.7 77.35,28.72 77.3,28.5`

`tests/files/cp.pmtiles` is map data from OpenStreetMap (ODbL), made by Protomaps.
