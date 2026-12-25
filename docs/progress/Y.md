# Y: diary and fog

## Y1 visits, commit 9917b2b

- `visits.rs` turns fixes into visits and moves with a guess of how somebody moved. `Fog` keeps known streets in small squares,
  with a check at the end of its bytes, so a damaged file gives an error.
- Tested with made up days: noise, holes, jumps, and a stay after a walk. No real recording was used.
- Next: ask the user when `sure` is below 0.6. A metro or a bus looks like a car, because only speed
  and time are known, not the lines. Only something above 160 km/h counts as a train.

## The pages, 25 December 2026

- `lib/diary/`: a file for each day with one line for each place (`diary.dart`), the day, fog, year with badges, find, photos, import and lock.
- `timeline.dart` reads the Timeline file of Android, of the iPhone, and the older files of Takeout. The forms are from what those files are
  known to hold; no real export of a person was used.
- The file is not encrypted by yfgo itself. The system keeps the folder of an app from other apps, and a lock with a number stands before the pages.
- Next: a real week on a phone, for the battery and for what the phone gives in the background.
