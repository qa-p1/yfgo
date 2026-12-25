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

## V1: Pages

- **Garage** (`/garage`): several vehicles with size, weight, use, plug, tank and the date of the next service, which yfgo tells in time.
  The one that is chosen counts in every way: limits, use, cost.
- **Fuel book:** one tap when you fill up, the use from full to full, the cost over time as a chart. Prices of your own, or the official
  open ones of Germany (with your own key), France, Spain, Italy and Austria, each written after its documentation and tested with
  written answers.
- **Chargers** (`/chargers`) from the index, better with your own key of Open Charge Map. **Trip with charging** (`/charging`) finds the
  best stops by weight, speed, climb and temperature. **Range** draws there and back on the map.
- **Keys** (`/keys`) are kept in the safe store of the system, and are never in a log or in a backup without a word.
- **Tests:** `test/vehicle` 9.
