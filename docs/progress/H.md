# H: heights, peaks and models

## H2 view, commit 9917b2b

- `heights.rs` reads height pictures (PNG and WebP), and gives contour lines, how steep it is, and the climb of a way.
  `view.rs` works out the skyline and which peaks are seen. `geo.rs` moves countries at their true size and finds the other side.
- Tested with 10 real pieces of ground, among them Kala Patthar, from where Everest is seen, and Fuji.
- A skyline of 150 km takes 20 to 40 ms.
- Next: `YfHeights.missing` says which pieces to load, then `give` them. Without them the answer is null, never a flat land.
- Mapterhorn could not be reached from this machine. The grids for the tests are from the terrarium heights on AWS.

## Models to print (make-5), commit 9917b2b

- `make.rs` makes one closed solid of the ground and one of each building, standing 0.6 mm deep in it, as STL or 3MF.
- The test counts that each edge has two sides, one in each direction, also for a real part of Delhi with 110,400 sides (2 ms) and
  for buildings whose lines cross. No printer and no slicer program has seen them yet.

## The pages, 25 December 2026

- `lib/outdoor/`: every peak you see (`/peaks`), water, huts and camps (`/huts`), the sea (`/sea`). Steep ground is a layer beside the height lines.
- Seen from Kala Patthar with the real heights and the real places of the open map: Pumori, Lingtren and 30 more stand where they stand.
- The skyline shows as soon as the ground is there, the names come after. The first look needs about 60 pieces of ground.
- Tides are turned into high and low water by a curve through three hours. Open-Meteo says itself that it is not for steering a boat, and the page says so.
- "Battery for days" asks the phone for a place every 60 m. How long a charge lasts then was not measured, no phone here.
