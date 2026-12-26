# Findings

What was tried, what answered and what did not. Tested on 24 December 2026. Add to it: what you saw, when, and what you chose.

## Maps

- The open planet map, `https://build.protomaps.com/20261224.pmtiles`, is 134 GB, zoom 0 to 15, and serves byte ranges. Delhi
  with suburbs is 36.6 MB, Amritsar 2.2 MB, India about 5.3 GB. Its makers ask apps not to load from there, so it is copied.
- Files in a GitHub release serve byte ranges too (answer 206). A file there may be at most 2 GB, so the planet is cut into parts
  of 1.9 GB.
- OpenFreeMap serves tiles without a key, as a second source for the online map.
- Some wrong names exist in OpenStreetMap, such as a `name:en` in another script. If a name for a language is not in a script of
  that language, use `name`.
- Some buildings in the tiles are lines or points. Shadows must skip these.

## Places

- Overture Places, release `2026-12-16.0`, on `https://overturemaps-us-west-2.s3.amazonaws.com/`: 99,022,406 places in 16 parquet
  files, 13 GB, no key. The box statistics of each row group let a reader load only a
  region: 55 MB for central Delhi, nearly all of it the 16 lists at the ends of the files, which are the same for every region and can be
  kept.
- In the same part of Delhi, Overture has 42,912 places and OpenStreetMap 5,743. Of Overture's, 35,058 have a phone number and
  21,415 a website.
- Many are weak. With a confidence above 0.7, and joined with OpenStreetMap by name and distance, 12,159 new ones were left and
  2,602 were the same as one that was there. The rest are kept in the pack too. The map shows them from close by, those with a phone or a
  website first, and a list of a kind has them after the sure ones (`on_map` in the core, `world/shops.dart`).
- Foursquare's open places are not in their public bucket any more, but an open copy is:
  `https://data.source.coop/fused/fsq-os-places/2025-02-06/places/`, 81 parquet files, no key, ranges work. In India it has 1,262,001
  places that are not closed, 635,124 with a phone. Overture took over 228,039 of India from Foursquare. Many are old: only those
  somebody looked at since 2020 stand by themselves, and as not sure. Older ones only complete a place that another list has.
- All the Places, run of 12 December 2026: 46,680,939 lines in a zip of 3.6 GB. Each of its 6,132 files can be read by itself with
  ranges. In India 95,678 places of 100 companies, 38,406 with opening hours. Overture has most of these places without the hours.
- What the lists give for Delhi and around it (77.0 to 77.35 east, 28.45 to 28.75 north), counted with
  `cargo run --release --example lists` in `rust/world`: Overture alone 247,912 places, with All the Places 249,579 and 2,112 with
  hours, with Foursquare 263,340. 100,818 of them are sure and of a kind that the map shows.
- Overture changed the names of its kinds in 2026 (`doctors_office`, `lodging`, `government_office`). Of 94.3 million places with a
  confidence of 0.25 or more, 13.8 million had a name that `kinds.json` did not know, 2.7 million of them no name at all.
- How sure Overture is says something. The share that a second list has too, in India, by confidence of the places of Meta: 0.5 percent
  at 0.5, 1.1 at 0.6, 1.5 at 0.7, 6.9 at 0.9. So the limit for a sure place is 0.6.
- GeoNames, December 2026: 423 MB for the world, in India 638,000 names, 546,000 of them villages. A village lies up to some kilometres
  beside where it is, so it is the same as one of OpenStreetMap with a like name within 5 km. 19,238 postcodes of India.
- Open Charge Map on GitHub: 266,691 chargers as one file each, 251,000 from partners with an open licence. One partner allows no
  use in apps. OurAirports was looked at: OpenStreetMap has the airports and their codes already.
- Wikivoyage in English: 284,000 entries with a position, in a file of 133 MB. Read by `bzip2` (MIT and Apache 2.0, in Rust alone).
- Overture's addresses are 28 GB and have none of India. They would make each square of places several times larger, so a house number
  is asked for online.
- Google and Apple allow nobody to keep or show their places outside their own maps. They are not a source.
- QRank, `https://qrank.toolforge.org/download/qrank.csv.gz`, 77 MB, says how often each Wikidata item is read. It is the best open
  sign for how known a place is.

## Routes

- BRouter's files at `https://brouter.de/brouter/segments4/` are the planet in 1,142 parts, 10.1 GB, made new each day. Delhi, Agra
  and Jaipur are in `E75_N25.rd5`, 51 MB. `reference/route` reads them.
- The files write "no height known" as the smallest 16 bit number. Adding it to a climb gives mountains in Delhi.
- The nearest crossing can be on a street that leads nowhere for a car. Take several near ones into the search.
- Town streets need slower speeds than their signs. With them, 7 km through Delhi takes 13 minutes at night. A public Valhalla
  server says 26. Learnt times (drive-15) and the town classes in the files bring this closer.

## Metro and bus

- Transitous, `https://api.transitous.org/api/v1/plan`, answers for London, New York, Tokyo, Toronto and Bengaluru, some with live
  times. Delhi and Mumbai gave nothing. Use the city's own GTFS files there, from the Mobility Database and otd.delhi.gov.in.
- OpenStreetMap has the lines of nearly every metro with all stations in order. 3,535 lines and 45,290 stations of the world are 1.3 MB as a
  timetable of our own, `assets/metro/world.yft`. To make it anew: ask an Overpass server for boxes of about 15 to 30 degrees (the question is in
  `rust/world/src/metro.rs`), put the answers into one folder as `*.json`, then `yfgo-world metro --from FOLDER --into assets/metro/world.yft`.
  overpass.private.coffee refuses large boxes at busy times, maps.mail.ru answered all but one.
- Its rides take 40 seconds for a stop and 52 km/h between, faster where stations are far apart: about 33 km/h over a line.

## Services that answered without a key

Nominatim, Mapterhorn heights, the terrarium heights on AWS, Sentinel-2 cloudless by EOX, Panoramax, RainViewer, Open-Meteo with
air, sea and place names, met.no, USGS earthquakes, GDACS, NOAA northern lights, OpenHistoricalMap, OpenSeaMap, OpenRailwayMap,
Waymarked Trails, OpenStreetMap notes, Mangrove reviews, adsb.lol.

## Services that did not answer from the test machine

Photon, Overpass, Geofabrik, Wikipedia and Commons (too many requests), OpenSky. They are well known and work for most networks, so
try them again. Open Charge Map wants a key: take chargers from OpenStreetMap and Overture, and let a person add a key.

## The screen

- A sheet that changes its height in steps of layout stutters and can end between two places. `reference/sheet` moves a finished
  picture and keeps its place as one number.
- A search page that opens at half height is hidden by the keyboard. It opens fully.
- Holding the map also counts as a tap when the finger leaves. Ignore the tap after a hold.

## Search and map data, 24 December 2026

- The pieces of the open planet map hold no opening hours and no phone numbers. The planet file of OpenStreetMap has them, so the
  world files are made from it. It is on `https://osm-planet-us-west-2.s3.dualstack.us-west-2.amazonaws.com/`, 96 GB, and serves byte ranges, so the
  program reads it in parts and never stores it.
- Protomaps ids of places are the OpenStreetMap id with the type in the bits above 44.
- Borders of countries and states are from Overture divisions, which come from OpenStreetMap: ODbL, so the app must name
  OpenStreetMap, as it does anyway. Made small, they are 3.3 MB in `assets/borders.zst`.
- Time zones and countries of a point come from data of OpenStreetMap too, ODbL.
- Sounds of Chinese signs are from the kMandarin list of Unicode's Unihan. Bright stars are from the Hipparcos list, and the
  paths of the planets from the short formulas of JPL.
- Packages added to the core, each MIT or Apache-2.0: `opening-hours`, `opening-hours-syntax` and `compact-calendar` for hours,
  `chrono` and `chrono-tz` for clocks of other places, `i_overlay` to join shades and clean crossing lines, `png` and `image-webp`
  for height pictures, `earcut` to fill roofs of models.
- Packages of `rust/world` only, not in the app: `ureq`, `parquet`, `arrow-array` and `bytes`, all MIT or Apache-2.0.
- The holidays of the hours package miss most feasts that follow the moon, so `holidays.rs` has its own list for about 60
  countries.
- Mapterhorn, Protomaps, brouter.de and QRank could not be reached from the machine where the core was made.

## Builds, 24 December 2026

- `health` and `permission_handler` ask for `compileSdk` 37. Gradle calls it "37.0", and cargokit read only whole numbers, so one line
  of `rust_builder/cargokit/gradle/plugin.gradle` is ours now.
- `maplibre-native` needs macOS 14.3, so yfgo starts there and not at macOS 13.
- `device_info_plus` needs the kit of iOS 26.1. The Mac machines have it, but it is not their usual one, so `build.yml` chooses the newest
  Xcode 26.

## Packages for the ways, 24 December 2026

- `audioplayers` 6.8.1 (MIT) plays the natural voices and the sounds: `sherpa_onnx` makes the voice but does not play it. On Linux it needs
  GStreamer.
- `flutter_local_notifications` 23.2.0 (BSD-3) and `timezone` 0.11.2 (BSD-2) say when it is time to leave while yfgo is closed.
- `wakelock_plus` 1.8.0 (BSD-3) keeps the screen on in guidance. 1.8.2 does not go together with `geolocator` 14.2.0.
- `google_mlkit_translation` and `google_mlkit_language_id` 1.0.3 (MIT, the kit of Google under its own terms, free) read signs in your
  language on the phone. Like the reader of pictures they are for phones only. `live_activities` went: it needs a second program.
- `camera` 0.12.2 (BSD-3) is for the dash recorder and for the arrows in the picture of the camera.
- The open router for places without a saved region is the Valhalla of FOSSGIS, `valhalla1.openstreetmap.de`. It could not be asked from the
  machine where the app was made. Its answers in the tests are written by hand after its documentation.
- Piper voices no longer speak with `sherpa_onnx` 2: it lost the part that turned letters into sounds, and answers with an empty sound. So
  the natural voice is Supertonic 3 (model OpenRAIL-M, code MIT, 129 MB): one model, ten voices, 17 of the 26 languages of guidance. On
  four cores of a computer a sentence of 3 seconds is made in 0.6 seconds. With three steps a listening model could not read back what it
  said, with five it could, so it takes five. Where it is late or makes nothing, the voice of the system speaks.

## The map from far, 24 December 2026

Measured by `tool/speed_far.dart` in `.github/workflows/far.yml` (run 51672961721) with the code that the app runs: 200 pieces of zoom 14
in Delhi, Berlin, Tokyo, São Paulo and Nairobi, 40 each, eight at once and then four at once, from an empty store.

- **Our world files on GitHub, asked from a runner of GitHub in the US:** median 28 ms, 95 of 100 within 781 ms, a first view of 8 pieces in
  389 to 857 ms.
- **OpenFreeMap, from the same runner:** median 102 ms, 95 of 100 within 360 ms, a first view in 139 to 462 ms.
- **Our world files, from a cloud machine in the US:** median 100 ms, 95 of 100 within 1073 ms, a first view in 555 to 1391 ms.

- A runner stands beside the storage of GitHub, so its median says little about a phone in Delhi. That is why the app measures both while
  it is used and asks the quicker one first. The slow ones of our own files are all in the first view: the directory of the area comes before
  its pieces. It is kept on the device, so the next start has it.
- When a source takes twice as long as usual (350 ms to 1.5 s), the other one is asked too and the first answer counts.
- Streaming is "slow" when the middle of the last 20 pieces took more than 700 ms, when half of the last 12 failed, or when the
  first map was not whole after 3 s. Only then yfgo loads an area around you by itself.
- GitHub leads each file of a release to a signed address on `objects.githubusercontent.com` that holds for 30 minutes. yfgo keeps it until a
  minute before its end, so a piece costs one question and not two.
- Later runs: own files 35 ms and 280 ms, OpenFreeMap 94 ms and 401 ms (25 December, the same runner). In a real piece of Delhi 56 of the 59
  signs that both maps have got the same kind.
- OpenFreeMap ends at zoom 14. `rust/core/src/omt.rs` cuts pieces of zoom 15 out of those, and gives OpenMapTiles the words of Protomaps. Its
  tests on real pieces run in `far.yml`, on the pieces that the same job records: the store of artifacts could not be reached from the
  machine where this was written, so they are not in the repository. Put them into `rust/core/tests/files/omt` to run them everywhere.
- A workflow that is only on a branch cannot be started by hand, so `far.yml` also starts when its own files change.

## Packages for search and places, 24 December 2026

- `record` 7.2.0 (BSD-3) listens to the microphone, `speech_to_text` 7.5.0 (BSD-3) asks the system's own ear when no model is loaded.
- `archive` 4.8.0 (MIT) unpacks the model for listening. `sherpa_onnx` 2.0.4 with Whisper tiny (116 MB, MIT) understood both English
  test recordings on Linux: 1.0 s for 6.6 s of speech and 1.5 s for 16.7 s, after 27 s of unpacking.
- `qr` 4.0.1 (BSD-3) makes the squares to scan. `image_picker` 1.2.4 (BSD-3) takes a picture.
- `connectivity_plus` 7.3.1 (BSD-3) tells Wi-Fi from mobile data, so large things wait for Wi-Fi.
- `workmanager` 0.10.11 (MIT) wakes yfgo at night for new maps, on Android and iOS. `fs4` 1.1.1 (MIT or Apache-2.0) in the bridge says how
  much room is free.
- `p256` 0.13 (Apache-2.0 or MIT) in the core signs reviews for Mangrove.
- `flutter_blue_plus` 2 has a licence of its own: free for persons and for those who earn nothing with it, paid for companies. yfgo uses
  it as `License.nonprofit`. Whoever sells a copy of yfgo needs their own licence for it.

## The map and what lies over it, 25 December 2026

- Route files are 9 to 17 percent of the map with 10 km around it (Delhi, Berlin, Nairobi, Shimla, Kansas). `world/sizes.dart` says 13 percent.
- The pieces of Protomaps have no rooms, floors or entrances. Floors (map-6) need our own small file from the planet file, made in `rust/world`.
- MapLibre 0.5 draws relief from Mapterhorn or AWS pictures in 3D with the buildings on it. Tried with AWS in Shimla.
- EOX gives only its 2016 pictures for free use by all. So two dates are compared with one day from space by NASA (250 m) or with an old map.
- A style that is just loading loses what is put on it. `MapHands` keeps it and puts it on again when the style is there.
- `mobile_scanner` 7.5.1 (BSD-3) reads square codes on Android, iOS and macOS.
- Vermillion and blue (`#D55E00`, `#0072B2`) keep apart for all three kinds of colour blindness. Pink and blue did not for red blindness.
- The lint of the Android Gradle plugin crashes on the comments of `camera_android_camerax`, so release builds skip it.

## Ways, driving and riding, 25 December 2026

- **An engine of Flutter for the whole process** on Android: guidance lives on when the window is swiped away, and the car can start yfgo
  without a window. The window must be `singleTask` then, two windows cannot share an engine.
- **The map in the car** is a second engine with the entry `carMap`. The plugin of the map knows engines apart by their number, so both
  draw at the same time. Only the parts that the map needs are added to it.
- **Lint of the Android build** fails inside the code of the camera plugin, so `lintVital` is off.
- **Ubuntu 22.04 of GitHub** needs `libunwind-dev` named before the packages of GStreamer, else apt gives up.
- **The lists of fuel prices** were written after their documentation. No one of them was asked from this machine.
- **No timetable says** whether a vehicle has air condition or which end of a platform is the right one, so yfgo does not either.
- **An iPhone** knocks with one length only while the screen is off, and tells no app when the Bluetooth of the car goes away.

## The world files of December 2026, made on 25 December 2026

- Run 51705491381: 146,145,938 places in 6.7 GB, routes 10.1 GB, map 140.6 GB, limits 104 MB. The places took 1 h 53 min on a runner.
- The run before it waited for ever at degree 3000: a place a few centimetres beside a whole degree lay in one degree before it was written and in
  the next one after, the writer gave up, and the threads were never told. Places are now sorted by the position as it is kept, and an
  error ends the run.
- The small world inside the app is the map to zoom 5 (15.1 MB) and 21,000 places (10.6 MB). Zoom 6 alone would be 45 MB.
- Real regions with places, from this machine: Delhi 5 km 12.6 MB in 9 s, Berlin 5 km 46.3 MB in 15 s.

What regions weigh, and in brackets what the formula said for the places:

- **Delhi, 5 km:** map 4.0 MB, places 5.7 MB (5.8 MB).
- **Berlin, 5 km:** map 16.2 MB, places 21.7 MB (23.4 MB).
- **Delhi, 20 km:** map 24.8 MB, places 37.6 MB (36.0 MB).
- **Berlin, 20 km:** map 71.2 MB, places 53.2 MB (43.3 MB).
- **Shimla, 20 km:** map 5.6 MB, places 1.1 MB (2.4 MB).
- **Nairobi, 12 km:** map 14.5 MB, places 8.6 MB (8.4 MB).

The size of the map is exact. That of the places is a guess and the page says "about": it was up to 19 percent too small in large regions, and too
large where few people live.

## The computer, 25 December 2026

- `desktop_drop` 0.9.2 (Apache 2.0) takes files that are dropped on the window, on Windows, macOS and Linux.
- Keys are taken with `HardwareKeyboard.addHandler` and not with `Shortcuts`: the map has no focus of its own, and a letter in a field must stay
  a letter.
- `GoRouter.restore` with the list of matches brings the pages of a tab back, with what was given to them.

## Smoothness

Measured with `tool/smooth.sh` on a machine that draws without a graphics card, so the times are long and only good for comparing.

- A sheet that is pulled made the map draw itself anew in every frame, because its padding followed. It takes the padding once the sheet rests
  (`Covered.rest`), and keeps its picture: 5 pictures for four pulls and not one for each frame.
- Houses that stand up take a third of the time of the map (24 ms against 17.7 ms for half of the pictures), and an opacity under 1 costs a second
  picture of the whole screen. They are shown only while the map is tilted, and are not see-through.
- A `symbol-sort-key` makes the engine draw each sign by itself: 171 parts for a picture and not 78. What is sorted already needs none.
- The compass speaks many times a second. Only what really changed goes to the map, and pages do not listen to it.

## Words of files

- `pdf-extract` 0.12.1, MIT, reads the words of a PDF for bookings (`files/text.rs`). A scanned page has none, and the app says so.
- Facts about countries (`assets/countries.json.gz`, made by `tool/countries.py`) are from Wikidata, CC0, and Wikivoyage, CC BY-SA 4.0. The dumps of
  Wikivoyage are used, because its address for programs refuses many questions in a row.

## Sealed messages between devices, 25 December 2026

- Crates `k256` 0.13 (Schnorr, as Nostr signs), `aes-gcm` 0.10 and `sha2` 0.10, all MIT or Apache 2.0, from RustCrypto. The browser reads the
  same with WebCrypto and nothing else.
- An event of kind 30078 with a random room name in `d`: a relay keeps only the newest of each writer, so whoever opens the link later
  still sees the last word. `relay.damus.io`, `nos.lol`, `relay.primal.net` and `nostr.mom` took and gave them without an account.
- mDNS and WebRTC were not needed: one small message every five seconds at most goes through the relays. Files between two devices in one
  Wi-Fi go through `core/net/lan.dart`.
- MET Norway gives hours for two and a half days and steps of six hours after that. Both are read.

## Usual speed limits, 25 December 2026

- `rust/core/src/guide/laws.rs` was compared with https://wiki.openstreetmap.org/wiki/Default_speed_limits, which names the law of each country.
  Eight were changed. Where towns have two limits by the width of the street, the lower one stands. Bangladesh, Sri Lanka and Malaysia are not
  in that list and stay as they were. A limit without a sign is marked as "usual" in the app.

## Two fingers on the clock of Flutter, 26 December 2026

- `break_test` with `BREAK=21` pressed the time picker of Flutter with two fingers while it was built and got "setState() called during build" from
  `_TimePicker`. Nothing of yfgo stands in the trace, and a release build does not check this.

## The first look at a far city, 26 December 2026

It could take 30 seconds and more, and sometimes it never came until the map was touched. The area around the person was quick, because yfgo
saves that. Three causes, found with a trace in the running app:

- **Pieces of the way were never taken back.** Whoever zooms from the world into a city passes ten zooms. All their pieces went on loading:
  66 to 87 questions and 13 to 28 MB for the 2 to 6 pieces of the city, which came last.
- **The first own piece could wait for ever.** In Riverpod 3 a provider that nobody listens to sleeps. When something that it watches changes
  while its future is not done, `ref.read(p.future)` never ends. `ref.sure(p.future)` (`core/sure.dart`) keeps it awake until it has its value.
  `test/core/sure_test.dart` shows both.
- **Up to seven answers in a row from GitHub** before the first own piece: the list of the world, the front of the map, two directories, and an
  address for each part. The first of them come with the app now (`tool/world_start.py`), and the address of a part is asked for ahead.

Measured by `tool/far_view.dart` in `far.yml` (run 51961830784, commits 431bbfb and eb6b94c) with the code of the app on a machine of GitHub, behind a
line that `tool/slow_line.py` makes slow. It is no phone in India, so only compare the numbers with each other. Until all pieces of the view are
there, after a zoom from the world into New York, San Francisco, London and Tokyo:

- **Weak line, 4 Mbit and 150 ms:** before 27.7, 18.1, never within 30 and 28.4 s. Now 2.6, 2.2, 2.5 and 4.2 s.
- **Good line, 20 Mbit and 60 ms:** before 4.8, 3.4, 6.5 and 4.8 s. Now 0.8, 0.8, 0.8 and 1.1 s.
- **A jump there by search, weak line:** before 4.0, 3.6, 3.9 and 5.5 s. Now 3.8, 3.0, 3.5 and 5.0 s. Good line: 1.7 to 2.0 s before, 1.2 to 1.5 s now.
- **OpenFreeMap away:** a jump never became whole before, now 2.9 to 3.1 s. **GitHub away:** a zoom took 2.8 to 6.1 s, now 0.8 to 1.1 s.

In the whole app on Linux, with only GitHub to be reached and the good line: the map of New York never came within 45 s before, now in 2.8 to 3.1 s. Its
first shops came after 25.6 s, now after 5.3 s, because the best known places of a square come first.

## What only a phone shows, 26 December 2026

Found by reading the code of the packages, because the tests stand in for them. `docs/device-tests.md` says how to see each.

- **geolocator** stops the location of an iPhone when it thinks that the person rests (`pauseLocationUpdatesAutomatically`), and does not begin
  again. An iPhone also lets nobody begin with the location from the back. So the diary asks for it before yfgo goes there.
- **audioplayers** leaves the sound of an iPhone taken after a sound. Music of other apps stays low until it is given back
  (`core/give_back.dart`).
- **flutter_tts** has one line for "it has ended", whoever speaks. Two of them in the app take it from each other, so there is one (`core/speak.dart`).
- **flutter_foreground_task** has one service, with the rights that it was started with. The one of a download may not use the location
  (`core/running.dart`).
- **wakelock_plus** is one switch for all. `core/awake.dart` counts who needs it.
