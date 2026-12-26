# Where the data is from

Every source yfgo uses, what it is for, what it allows, and the limits the app keeps. The page "Where facts come from" in the
app is made from `assets/sources.json`, which says the same. Read the terms again when you build a part, and write a change here.

Every request has the user agent `yfgo/<version> (+https://github.com/qa-p1/yfgo)`.

## In the world files

- **OpenStreetMap,** ODbL 1.0. Credit "© OpenStreetMap" on the map, always. Through **Protomaps** (planet map, credit in the
  sources page).
- **Overture Maps, places,** CDLA Permissive 2.0. Credit in the sources page.
- **Foursquare Open Source Places,** Apache 2.0, "© 2024 Foursquare Labs, Inc." in the sources page. Read from the open copy on
  source.coop, the version of February 2025. Newer ones need an account on Hugging Face.
- **All the Places,** CC0. What companies say on their own pages about their branches, with opening hours. A new zip file each week.
- **GeoNames,** CC BY 4.0. Villages, hills and landmarks that OpenStreetMap does not have, and postcodes. Not its hotels: many are gone.
- **Open Charge Map,** CC BY 4.0, the open copy of its list on GitHub. Only chargers of partners that allow everybody to use them
  (`OPEN` in `rust/world/src/more.rs`).
- **Wikivoyage,** CC BY-SA 4.0. What travellers wrote about a place, its price and how to get there, always shown with its name and a link.
- **BRouter** route files, from OpenStreetMap (ODbL), format MIT.
- **QRank,** how often Wikidata items are read, public domain.
- **Wikidata,** CC0. **Natural Earth,** public domain, for borders seen from far.

## Asked while the app runs

Each has a limit, a time to keep answers, and a second choice.

- **Online map:** OpenFreeMap and our own world files. Whichever was quicker lately is asked first, the other one when that is late.
- **Floors inside buildings:** Overpass, first the server of private.coffee, then two others of the list in the OpenStreetMap wiki. One
  question for one building that somebody opened, never more than one at a time, kept for 30 days.
- **Heights:** Mapterhorn (its planet file by ranges for a region), then the terrarium tiles on AWS. Keep 90 days.
- **Satellite:** Sentinel-2 cloudless by EOX, the 2016 set (CC BY 4.0, credit on the map while seen). Zoom to 14.
- **Search online:** Photon, 1 request a second, only 400 ms after the last letter, added below. Nominatim only for a whole address
  after return is pressed, 1 a second, never while typing, as its terms ask.
- **Pictures:** Wikimedia Commons by Wikidata item, then by place. Show author and licence on each. Keep 30 days.
- **Words:** Wikipedia summaries, in the person's language, then English (CC BY-SA, with a link).
- **Street pictures:** Panoramax (licence is shown for each).
- **Reviews:** Mangrove, read and written (CC BY 4.0). The key is made on the device.
- **Weather, air, sea:** Open-Meteo (CC BY 4.0, free for apps that earn nothing), with the place rounded to 10 km. Then met.no. The air layer
  asks for points of a coarse net over the map.
- **Rain:** RainViewer, past two hours. Credit while seen.
- **Ways without a saved region:** Valhalla of FOSSGIS, 1 request a second, a name in the user agent, and its name beside the way. Only the
  stops and the kind of travel are sent.
- **Metro, bus, train:** Transitous, 1 request a second. Then GTFS files of the city from the Mobility Database, each with its own
  licence, saved with a region. Where neither has one, such as in Delhi and Mumbai: the metro lines of OpenStreetMap, inside the app as
  `assets/metro/world.yft`. The app says then that the minutes are worked out.
- **Shared bikes:** GBFS files listed by MobilityData.
- **Warnings:** GDACS and USGS (public). Fires: NASA GIBS pictures. Storms: NOAA.
- **Northern lights:** NOAA. **Darkness of the sky:** a small picture made once from VIIRS, in the app.
- **Planes:** adsb.lol (ODbL), and adsb.fi when the first one is busy (personal use, with credit). Every 15 s, only while the page is open.
- **One day from space:** NASA GIBS, only while two maps are compared. Keep 30 days.
- **Old maps:** OpenHistoricalMap (CC0 and others, credit while seen).
- **Trails, sea marks, railways:** Waymarked Trails, OpenSeaMap, OpenRailwayMap. Only while the layer is on. Keep 30 days.
- **Changes to the map:** the OpenStreetMap API with the person's own OpenStreetMap account, asked for only when they fix
  something. Notes work without an account.
- **Fuel prices:** open lists of Germany (own key), France, Italy, Spain and Austria. Elsewhere the person's own price.
- **Traffic:** TomTom, only with the person's own free key.
- **More with an own free key,** read on 25 December 2026. **OpenWeather:** pictures of rain, clouds, wind and heat, 60 questions a minute, ODbL, credit on
  the map. **World Air Quality Index Project:** measured air, only in apps that cost nothing, always with the names of who measures, nothing passed on.
  **Windy webcams:** each picture links to its page, "Webcams provided by windy.com", and pictures live ten minutes. **Mapillary:** street photos, CC BY-SA.
- **Not used, and why:** Google Places may not be shown on another map. Ola Maps may not be used in a product that competes with it. Foursquare asks money
  for hours, photos and tips, and its free part is in our world files already. HERE wants a credit card.
- **Natural voice and listening:** Supertonic 3 (OpenRAIL-M) and Whisper tiny (MIT), packed by sherpa-onnx, loaded from its releases only
  when wanted.
- **Money:** Frankfurter, the rates of the European Central Bank. Keep a day.

## Not used

Google, Apple and Foursquare places, live traffic taken from other apps, and pictures or ratings from sites that do not allow it.
