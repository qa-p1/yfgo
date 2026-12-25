# C

- 25 December 2026: together: live rooms, meet, middle, find, draw. Tests in `test/`, looked at in the real app with the real services.

## The same on several devices, 25 December 2026

- `lib/core/link/same.dart`: rows of the database go in 24 sealed parts (2 for a list or a trip) to the relays, each device says all that it has and takes
  what is newer. Nobody has to be there at the same time. A change sends only its part.
- Of a shared list friends see the place, its name and the note; not the rating, the photos or other lists. Tested with two devices and a relay in the test.
- One part may have 24 KB packed. More than about 4 MB of places in all does not fit; the page says so and points to the backup file.
- Photos, recorded ways and the points of the diary are not sent. The backup file (`lib/system/backup.dart`) has them.
