# Requests

Changes one group needs in the files of another. Empty is good.

- **From G1 to the search half (`rust/core/src/tiles.rs`):** please write three small readers over `Tiles`. `route::Names::street(a, b)`
  gives name, number, `turn:lanes` and the town on the sign of the street line within 12 m and 20 degrees, in the direction from `a` to
  `b`. `route::MapStreets::streets(bounds)` gives the street lines of the deepest pieces, cut at the edge of each piece without its
  buffer, with OpenStreetMap's word for `highway`. `route::Signs::along(line)` gives cameras, bumps, schools, crossings and the limits
  of height, width, length and weight within 12 m of a line. Without them ways work, but have no street names.
- **From W1 to M3 (`rust/core/src/sky`):** `route::Share` is `Fn(&[Point], i64) -> f32`, the share of a street's line that is in the
  shade at a moment. It is asked once for each street that a search touches, so it must be quick.
