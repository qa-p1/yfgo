# S: search

## S1 find, commit a587194

- By name, sound, kind and in any script. Languages of the scripts are read without the internet, with Chinese as pinyin.
- Measured with 5 million made up places: 357 MB, opens in 0.5 ms, 15.5 ms for most questions and 23.4 ms for the slowest.
  This is the test machine, not a phone.

## S2 and S3 understand, commit 0d0a31d

- `search/ask.rs` reads whole sentences: kinds, near what, open now, prices, and ways from one place to another.
  `codes/` reads and writes plus codes, geohash, MGRS, UTM, links of other map apps and more.
- All cases of docs/spec.md under "Smart search" are tests in `rust/core/tests`: 29 tests, all pass.
- Next: `YfIndex.open` takes a list of files, so one index for each region. The app gives the time, the place and the language in.
