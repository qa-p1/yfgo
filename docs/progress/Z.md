# Progress of Z

What was done for "You", the settings and the parts of the system.

## Z1: You, all tools, everything it does, 25 December 2026

- **Where:** `lib/system/`. Pages `/you`, `/tools`, `/features`, `/net`, `/look`, `/units`, `/language`, `/about`.
- **All tools** and **Everything it does** are made from the entries of all folders and from `assets/features.json`, which
  `tool/features.py` makes from `docs/features.md`. Only what is ticked there is shown in the app.
- **Who yfgo talked to** counts in the client, shows it as it happens, and keeps thirty days in the table `asked`. Each reason has a switch.
  `YfClient` throws `SwitchedOff` before a socket opens.
- **Colours:** black and white as in yfvp, on the pages, on the map and in the icon. The way is black on a light map and white on a dark one.
- **Tests:** `test/system`, `test/core/client_test.dart`.

## Z2: fun, 25 December 2026

- **Where:** `lib/fun/`. Pages `/anywhere`, `/guess`, `/hunt`, `/hunt/play`, `/slow`, `/straight`, `/names`, and the card `SomethingNew` on the
  start page. Letters from streets are part of `/make/run`, the favourite corner is part of the year in the diary.
- **Guess the city** draws the streets with `Drawing` (now in `lib/world/`), from the saved map or from the internet once. The city of a day comes
  from the number of the day, so all people have the same one.
- **Treasure hunt** goes as `yfgo://hunt#…`, packed JSON. A clue is found within 22 m and half of what the position is off.
- **Take me anywhere** believes a sight only when the map or the encyclopedia knows it, because lists of shops call travel agencies sights.
- **Street names** are a guess from the name alone, and the page says "perhaps".
- **Tests:** `test/fun`.

## Widgets, keys, quiet mode, watch and signs

- Android has four widgets for the home screen: search, now, a list, a small map (`lib/home_screen.dart`, `Glances.kt`). An iPhone app that is
  not from the store cannot have any.
- Sources with an own free key stand in `lib/core/keys.dart` and on the page for keys. Without a key nothing of them is asked.
- "Leave no trace" (`lib/core/quiet.dart`) keeps searches, places and the diary from being written.
- Each turn can be a notice of its own (`Tell.turn`): watches show the notices of the phone.
- `/sign` reads the words in a photo and translates them, on the phone (`lib/core/translate.dart`).
