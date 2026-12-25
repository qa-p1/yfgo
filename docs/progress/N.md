# N

- 25 December 2026: local: driver, prayer, street food, water, holidays; safe: help card, call, walk with me. Tests in `test/`, looked at in the real app with the real services.

## Fix the map, 25 December 2026

- `lib/fix/` and `lib/core/fixes.dart`. What a person changes is kept on the device and is right on their own map at once. OpenStreetMap gets a note, which
  needs no login; a mapper puts it into the map. Changing the map itself needs a login: that opens openstreetmap.org at the place.
- A login inside yfgo needs a number for the app from openstreetmap.org, which only the owner of yfgo can ask for. So there is none yet.
- Tried from the real app with the test server (`YFGO_OSM=master.apis.dev.openstreetmap.org`): the note arrived. The real server was never written to.
- Hours of a sign are read on the device and shown as seven days to check. `test/fix/read_hours_test.dart` has the signs that it knows.
