# Progress of B

What was done for cycling on the Rust side. Sensors, the recorder and the pages are not in it.

## B1: Ways and heights (Rust)

- **Where:** `rust/core/src/route/bike.rs`. City, road, gravel and mountain are `By::Bike`, `RoadBike`, `GravelBike`, `MountainBike`.
- **Tests:** all four get through Delhi; a rider goes 780 m around a hill of 60 m that a car drives over; a ramp of 12 percent is
  hard; the picture of the climb covers the whole ride.
- **Not done:** the climb of ten known rides. There are no real heights of known rides on this machine. The climb counts only
  rises of more than 3 m, as in the reference.
- **Free bikes** (GBFS) need the network and belong to the Dart side.

## B1: Pages, recorder and sensors, 24 December 2026

- **Where:** `lib/bike/`, `lib/world/bikes.dart`. Pages `/bike`, `/bikes`, `/record`, `/record/kept`, `/sensors`. The four riders are also in
  directions.
- **Recorder:** every second is a line in `record/now.csv` before the next one comes. After the app was killed the ride is there, on hold.
  It waits after ten seconds within 8 m and goes on 12 m from there. Kept rides are a row in `tracks` and a GPX file in the folder `tracks`,
  with heart rate, power and cadence. GPX, TCX and FIT carry all three now (`cargo test files`: 11 passed).
- **Heights** of a ride are those of the satellites, calmed, and only what is more than 4 m counts.
- **Sensors:** the open profiles for heart rate, power and cadence. They join again by themselves. Tested with written messages, never with a
  real strap. See `docs/device-tests.md`.
- **Shared bikes:** Transitous first, then the city's own GBFS list from the catalogue of MobilityData. Both were written after their
  documentation and could not be asked from this machine.
- **Tests:** `test/bike` 13 passed.
