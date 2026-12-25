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
