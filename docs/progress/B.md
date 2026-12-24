# Progress of B

What was done for cycling on the Rust side. Sensors, the recorder and the pages are not in it.

## B1: Ways and heights (Rust)

- **Where:** `rust/core/src/route/bike.rs`. City, road, gravel and mountain are `By::Bike`, `RoadBike`, `GravelBike`, `MountainBike`.
- **Tests:** all four get through Delhi; a rider goes 780 m around a hill of 60 m that a car drives over; a ramp of 12 percent is
  hard; the picture of the climb covers the whole ride.
- **Not done:** the climb of ten known rides. There are no real heights of known rides on this machine. The climb counts only
  rises of more than 3 m, as in the reference.
- **Free bikes** (GBFS) need the network and belong to the Dart side.
