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
  2,602 were the same as one that was there. The prototype has 7,296 of them, only the kinds that people look for. The rest are kept in the pack but shown only when somebody types their name.
- Foursquare's open places are not in their public bucket any more. They are not needed.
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
