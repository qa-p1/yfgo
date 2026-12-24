# Progress of V

What was done for fuel and charging on the Rust side.

## V1: Use, stops, range (Rust)

- **Where:** `rust/core/src/route/charge.rs`, and `Roads::charged` and `Roads::range`.
- **Tests:** a trip of 590 km over a pass, at 20 and at -10 degrees, driven again point by point: the charge never goes under the
  lowest one that was set, and enough is left at the end; the use from five fills; there and back is half as far as one way;
  cold makes the range smaller.
- **How:** drag, rolling, stops, climb, heating. The physics is set so that a usual mix on a mild day gives just the use that the
  person entered, or a usual one for the kind of vehicle.
- **The way down** gives energy back on a planned trip. In the range on the map it is free but gives nothing, so the range is a
  little careful.
