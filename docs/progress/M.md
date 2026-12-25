# M: sun, moon and shade

## M3 sky, commit 547c694

- `sky/` has sun, moon, 24 hours of light, bright stars and planets, prayer times, the direction to Mecca and the shade.
- The sun is within 0.1 degrees at 12 places and dates. This was checked with PyEphem. The pages of NOAA were not asked.
- Shade of 3,000 buildings: 25 ms.
- Next: make `YfBuildings` once for the picture and ask it for each moment. For ways in the shade, `sky::Buildings::share` with
  `sky::sun` gives what `route::Share` wants. It knows only the buildings that were put in.

## M1 to M5 the map, last commit f5be1bd

- Eight looks and one of your own, night at sunset, names in your language, the local one of the state in view, or both, words up to twice
  as large, kinds to hide, a palette for colour blindness. Names that nobody has written in Latin letters get them on the device.
- `/layers` with every layer as one `MapLayer`: metro and rail, cycle paths and routes, trails, ski slopes, rain, air, sea marks, railways,
  contours, relief, street photos, step free places, house numbers, borders, old map. A layer says when it needs the internet and is credited.
- `world/known.dart` lifts known places over the others when the map rests. Street names now come before signs.
- `/map/compare`, `/map/time`, `/sun`, `/point`, `/sources`. Arrows at the edge to you and to your target. Zoom at the right edge.
- Tests: `test/map` (24). Relief with real heights was seen in Shimla, shade and tilt in Delhi, one finger zoom with a mouse.
- `MapHands`: `addLayers`, `removeLayers`, `goal`, `knowAlso`. A layer may use `Inks.words` and `Inks.wordsHalo`, and the look puts its colours in.
- Gaps: floors inside buildings (map-6) are not built, because the pieces have no rooms. RainViewer, Open-Meteo, OpenHistoricalMap, NASA and
  the trail layers could not be reached from the machine where this was written.
