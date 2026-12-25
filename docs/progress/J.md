# Progress of J

What was done for trips.

## J1 to J3: Plan, fill, bookings, money, packing, good to know, 25 December 2026

- **Where:** `lib/trips/`. Pages `/trips`, `/trips/new`, `/trips/stop`, `/trips/fill`, `/trips/bookings`, `/trips/book`, `/trips/money`,
  `/trips/pay`, `/trips/pack`, `/trips/country`.
- **A trip** is rows of `Table.trips`, one for each thing, so that two devices can later change it at once.
- **Fill my day** proposes only what is open from the moment one comes until one goes, with food at noon and in the evening, and what lies outside in
  the light. Shops that call themselves a market are left out (`worthGoing`).
- **Bookings** are read by `read_booking.dart` from the words of a PDF, a pass, a mail, a calendar file or a picture. The person sees what was read
  before it counts. The texts of the tests are made after real ones, with other names. No real ticket was read yet.
- **Tests:** `test/trips`.

## Bring, give and draw, 25 December 2026

- **Where:** `lib/saved/import.dart` (reads the files), `/import`, `/saved/export`, `/sketch` with the layer `sketch`.
- **Lists of Google Takeout** have no coordinates. Their links hold `0x…:0x…`, and the first number is a cell of S2 (Apache 2.0, the way it is
  counted is public). It lies from some metres to 3 km beside the place, so `Search.named` looks for the name close to it: on the device
  first, then at Photon, one a second. With no answer the cell stays.
- **Many rows at once** go through `Db.together` and `YourPlaces.bring`: one transaction, and whoever listens hears once.
- **Tests:** `test/saved/import_test.dart`.

## Film and book, 25 December 2026

- **Where:** `lib/trips/story.dart` (days as chapters), `story_page.dart` (`/trips/film`, `/trips/paper`), `paper.dart`, `lib/world/film.dart`,
  `film_page.dart`, `pdf_pages.dart`.
- **The film** runs on the map of the app itself, half a minute for a day, and rests where a photo is. It is not written as a video file: the phones have
  no free encoder that every system brings. Recording the screen gives one, and the page says so.
- **The book** is a PDF of A4 pages drawn as pictures with 150 dots for an inch, so any script looks right. Each page is packed before the next.
- **Tests:** `test/trips/story_test.dart`.
