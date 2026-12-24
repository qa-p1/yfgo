# yfgo prototype

A working picture of the app, for the people and agents who build it. Open `index.html` through any small web server.

- `engine.js` thinks: streets, ways, search, sun, address codes. No page code in it.
- `mapstyle.js` makes every look of the map from a list of colours.
- `features.js` is the list of everything yfgo does. The app's page and the spec are made from it.
- `app.js`, `pages.js`, `tools.js`, `start.js` are the screens.
- `data/` is central Delhi, cut from OpenStreetMap (ODbL), Overture Places (CDLA Permissive 2.0), open height tiles and Sentinel-2 cloudless 2016 by EOX (CC BY 4.0).
- `lib/` is MapLibre GL JS 5.24.1 (BSD 3-Clause). Icons are Phosphor (MIT).
