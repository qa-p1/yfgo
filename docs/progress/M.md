# M: sun, moon and shade

## M3 sky, commit 547c694

- `sky/` has sun, moon, 24 hours of light, bright stars and planets, prayer times, the direction to Mecca and the shade.
- The sun is within 0.1 degrees at 12 places and dates. This was checked with PyEphem. The pages of NOAA were not asked.
- Shade of 3,000 buildings: 25 ms.
- Next: make `YfBuildings` once for the picture and ask it for each moment. For ways in the shade, `sky::Buildings::share` with
  `sky::sun` gives what `route::Share` wants. It knows only the buildings that were put in.
