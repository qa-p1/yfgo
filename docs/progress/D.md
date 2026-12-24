# Progress of D

What was done for driving on the Rust side. The service, the voices and the pages are not in it.

## D2: Matching (Rust)

- **Where:** `rust/core/src/match/`, reached as `Roads::matched(track)`. In the crate the module is called `matching`.
- **Tests:** 20 tracks over real streets of Delhi by car, bicycle and on foot, with made up errors of 4 to 9 m that drift: 98.2 of 100
  positions are on the right street, and the length is within 6 percent. A jump of 200 m, 90 s at lights, a tunnel of 45 s and a street
  12 m beside it have tests of their own.
- **Not done:** tracks that were recorded on a real phone. There are none here.
- **The kind of travel** is guessed from the speeds. `matched_as` takes it when it is known.
