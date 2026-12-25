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

## S4 and S5 the search page and what hangs on it, last commit b56b1b7

- One field for places, streets, house numbers, kinds, coordinates, links, own names, settings and tools. Answers of the index first, Photon
  below them, never above. Around me, filters, along the way, nearest help, a drawn circle, pictures, voice, links, `/near/:kind`, `/pick`.
- `test/data/searches.json`: 310 searches in ten cities (`test/data/cities`, cut from the world files), all cities in one index. 302 of 310
  have the right place among the first three, and no other city leads. Median 17 to 20 ms, 95 of 100 under 50 ms on the test machine. The test
  fails under 97 percent. The set was written by hand from the names that are in the data.
- Short forms are written out in `search/rank.rs` (`hbf`, `stn`, `rly`, `sbi`).
- A known place with exactly the name typed comes before a more famous one that only sounds alike (Tokyo and Togo, Sydney and Sudan), and leads
  from anywhere. Tested on the small world inside the app with eleven cities from three places.
- Whisper tiny understood two English recordings on Linux. A microphone was not tried.
- Gaps: phone numbers in a picture are not looked up. Text in Devanagari in a picture needs a second ML Kit package. Pictures cannot be read on
  Windows and Linux.
