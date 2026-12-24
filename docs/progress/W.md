# Progress of W

What was done for walking on the Rust side. The pages are not in it.

## W1: Kinds of walks (Rust)

- **Where:** `rust/core/src/route/walk.rs`, wishes in `cost.rs`.
- **Tests:** rounds of 20 to 90 minutes in real streets of Delhi are within 10 percent of the minutes, end where they start, and
  differ for each seed; a surprise goes where the person was not; a heart, a star and an L in Delhi lie within 12 percent of their
  shape; no stairs means none; the shady way has more shade than the fast one.
- **Shade and life of a street** come in as functions in `Extra`: the line of a street and the moment in, a share from 0 to 1 out. The
  test uses a made up sun. The real shadows of M3 have to be plugged in, and then the test at 15:00 in June can be written.
- **Kerbs** are mostly not mapped. `has.unknown_kerbs` counts the crossings where nobody knows, so that the page can say it.
- **Longest straight walk** (`Roads::straight`) may begin up to 250 m from the person.

## W1 and W2: Pages, 24 December 2026

- **Where:** `lib/walk/`, `lib/world/tales.dart` (stories), `lib/core/steps.dart` (steps and songs), `lib/guide/{look,camera_page}.dart`.
- **Round trip and Surprise me** (`/walk/round`): 10 to 120 minutes on foot or by bike, quiet, shady, any street, or new streets. Without saved
  streets those around come from the world files, and then three points on a ring go to the open router. Rounds in the test region are within
  12 percent of the minutes for all wishes. Shade counts the real buildings now.
- **Walking guide** (`/walk/guide`): up to five stories within 1.1 km, a round past them, and each is told within 60 m, once a month, only
  while no turn is near. Stories come from the saved region, then from the articles of Wikipedia around (asked for a square of about a
  kilometre, not for the exact place), then from facts of the map. It also names what is in front when one turns.
- **Just an arrow** (`/arrow`), **Step free** (`/walk/free`), **Steps, not minutes** (`/walk/units`). The length of a step is learnt while
  guidance on foot runs: the phone counts, the satellites measure.
- **Camera:** compass and "up" of the phone put arrows on the street. No ARKit and no ARCore: those need a session of their own beside the
  camera of the page, and the compass is what decides the direction either way. Not tried on a phone.
- **Tests:** `test/walk` 18 passed.
- **Not known to the map:** lifts have no places in the index, so they are used in ways and not listed.
