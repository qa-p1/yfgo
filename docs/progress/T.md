# Progress of T

What was done for metro, bus and train on the Rust side. Transitous, live times and the pages are not in it.

## T1: Timetables (Rust)

- **Where:** `rust/core/src/transit/`. `make_times` turns published GTFS files into one `times.yft`, `Times` opens it.
- **Tests:** `cargo test -p yfgo-core transit` gives 17 passed with those of the clock. 100 trips through the metro of Delhi arrive at the very second that a
  simple search over every connection finds. The stations and their order are the real ones of the prototype, the times are made up.
  The last and the first train, a holiday, the days after the timetable ends, "be there at nine", over midnight, a night bus that
  comes about every 20 minutes, two timetables joined, a bicycle to the metro, damaged files.
- **Not done:** the real GTFS of Delhi Metro and answers of Transitous. Neither can be loaded on this machine.
- **Measured** (release build, 4 shared cores), a made up city with 6,000 stops, 400 lines and 1.96 million stop times: made from a zip of 10 MB
  in 2.4 s, 111 KB as `times.yft` (real cities repeat themselves less and will be larger), opened in 6 ms, a plan in 21 ms, "be there at"
  in 177 ms, a board in under 1 ms.
- **Time zones:** the core has no clock, so `zones.txt` holds the rule of each zone as it is now, from the time zone database (public
  domain). When a country changes its summer time, this file has to be made again.
- **Walks to and from stops** are guessed from the straight line. The bridge puts real ways in their place when streets are there.
- **Written by hand** and not with `gtfs-structures` and `raptor`: no new dependency, and the file can be read piece by piece.
- **What GTFS does not have:** which vehicles are air conditioned, and at which end of the platform the exit is. The page must not
  claim either. The nearest entrance by number is there where a city publishes entrances.
