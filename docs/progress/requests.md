# Requests

Changes one group needs in the files of another. Empty is good.

- **From O2 to the regions in Dart:** when the world files cannot be reached, `yf_make_index` takes no places and works from the map alone.
  Make the index again later, because hours and phone numbers are missing until then. Check that `world/update.dart` does it.
- **From S3 to J, E2 and L2:** sockets and emergency numbers of a country, and the Timeline file of Google, have no code in the core.
- **From M4 to F7:** floors, entrances and lifts (map-6, place-9, safe-6) need a small file of their own from the planet file, made in
  `rust/world` like `limits.rs`.
