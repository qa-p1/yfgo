# Ways with no internet

A small Rust library that reads BRouter's open route files and finds ways in them. It is tested on real data and
meant to be moved into `rust/core/src/route/` and extended there.

- **The files:** `https://brouter.de/brouter/segments4/`, 1,142 files of 5 by 5 degrees, 10.1 GB for the whole planet,
  made new from OpenStreetMap every day. Delhi, Agra and Jaipur are in `E75_N25.rd5`, 51 MB.
- **What is read:** crossings, streets with their bends, heights in quarter metres, one way rules, forbidden turns, and
  the tags in `src/lookups.dat`: kind, surface, limit, light, lanes, toll, bridge, tunnel, access, and estimated noise,
  traffic, forest, river and town.
- **What is not in the files:** street names, house numbers and turn lanes. Names come from the map tiles, matched by place.
- **Measured** on a cloud machine with four slow cores: 7 km through Delhi in 0.1 s, Delhi to Agra (208 km) in 1.2 s,
  Delhi to Jaipur (301 km) in 0.8 s, each from cold.

Try it: `cargo run --release -- <folder with .rd5 files> 77.21795,28.63165 77.2506,28.5933 bike quiet`

`src/bits.rs`, `src/file.rs` and `src/lookups.dat` follow BRouter's format, MIT licence, see `BROUTER-LICENSE`.
