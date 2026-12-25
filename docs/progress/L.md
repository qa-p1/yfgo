# Progress of L

What was done for saved places.

## L1: Lists, stars, tags, homes, 25 December 2026

- **Where:** `lib/saved/`, `lib/core/lists.dart`. Pages `/saved`, `/saved/list`, `/saved/choose`, `/saved/homes`, `/remind`, `/remind/new`.
- **Lists** have a face, a colour and an order. A list with a rule fills itself from the places of the person.
- **Homes** keep their hours with them. `guessNext` offers the way there before they begin, and the way home after them.
- **Reminders** keep the nearest matching places around the person and look for new ones after 1.2 km. The background position of the phone
  itself was never tried on a real phone. See `docs/device-tests.md`.
- **Tests:** `test/saved`, `test/core/next_test.dart`.
