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
- **Not done:** film, book, travel together.
