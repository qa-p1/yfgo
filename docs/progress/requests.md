# Requests

Changes one group needs in the files of another. Empty is good.

- **From G1 to the release data (`rust/world`):** the map pieces have no `turn:lanes`, `destination`, `maxheight`, `maxwidth`,
  `maxlength` or `maxweight`. If a small file with them can be made from OpenStreetMap, `route::Names` and `route::Signs` take it as is.
- **From G1 to the pages:** call `YfRoads.useMap` after `YfRoads.open` and again when regions or the language change.
- **From W1 to M3 (`rust/core/src/sky`):** `route::Share` is `Fn(&[Point], i64) -> f32`, the share of a street's line that is in the
  shade at a moment. It is asked once for each street that a search touches, so it must be quick.
