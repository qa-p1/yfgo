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
