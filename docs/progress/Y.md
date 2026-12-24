# Y: diary and fog

## Y1 visits, commit 9917b2b

- `visits.rs` turns fixes into visits and moves with a guess of how somebody moved. `Fog` keeps known streets in small squares,
  with a check at the end of its bytes, so a damaged file gives an error.
- Tested with made up days: noise, holes, jumps, and a stay after a walk. No real recording was used.
- Next: ask the user when `sure` is below 0.6. A metro or a bus looks like a car, because only speed
  and time are known, not the lines. Only something above 160 km/h counts as a train.
