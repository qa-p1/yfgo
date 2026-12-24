# Requests

Changes one group needs in the files of another. Empty is good.

- **From G1 to the release data (`rust/world`):** the map pieces have no `turn:lanes`, `destination`, `maxheight`, `maxwidth`,
  `maxlength` or `maxweight`. If a small file with them can be made from OpenStreetMap, `route::Names` and `route::Signs` take it as is.
- **From G1 to the pages:** call `YfRoads.useMap` after `YfRoads.open` and again when regions or the language change.
- **From W1 to M3 (`rust/core/src/sky`):** `route::Share` is `Fn(&[Point], i64) -> f32`, the share of a street's line that is in the
  shade at a moment. It is asked once for each street that a search touches, so it must be quick.
- **From O1 to the regions in Dart:** a region that is open is mapped into memory, and Windows does not let anybody write over it.
  Write a newer one into a new folder, open it, close the old one, then remove the old folder.
- **From O2 to the regions in Dart:** when the world files cannot be reached, `yf_make_index` takes no places and works from the map
  alone. Make the index again later, because hours and phone numbers are missing until then.
- **From F7 to the release workflows:** `.github/workflows/world.yml` has never run. Start it by hand once and check `world.json`
  in the release `world` before the app relies on it.
- **From M3 to W1:** `route::Share` can be made with `sky::Buildings::share` and `sky::sun`. Make the `Buildings` once from the
  pieces along the way, not for each street.
- **From F7 to G1:** the small file with `turn:lanes`, `destination` and the limits of height, width and weight is not made. The
  program reads the same planet file, so `rust/world/src/planet.rs` is the place for it.
- **From S3 to nobody yet:** sockets and emergency numbers of a country, and the Timeline file of Google, have no code in the core.
