# G7: files of other apps

Commit c032025.

- `files/` reads and writes GPX, KML, KMZ, GeoJSON, TCX and FIT. Damaged files give an error and never a crash.
- GPX with 200 MB and 2.1 million points: 1.4 s. GeoJSON with 111 MB: 0.46 s.
- Next: the Timeline file of Google is not read.
