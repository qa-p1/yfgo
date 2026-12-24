# Places

Two small programs that show how yfgo gets eight times as many places as OpenStreetMap has alone. They are the model for
`rust/world` and `rust/core/src/pack`, which do the same in Rust.

- `box.py` reads all Overture places inside a box from 16 files of 13 GB, and loads 55 MB for central Delhi. No key.
- `join.py` joins them with OpenStreetMap, so that one place is shown once.

Overture Places: CDLA Permissive 2.0. OpenStreetMap: ODbL.
