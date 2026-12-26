<img src="assets/icon/icon.png" width="96" alt="The yfgo icon: a white road on black">

# yfgo

**The map that thinks along, with or without internet.** Search, directions, metro, trails, trips and offline maps of any
size, in one app. No account, no ads, nothing sold.

Free. Android, iOS, Windows, macOS and Linux.

<p>
  <img src="docs/pictures/map.png" width="24%" alt="The map with shops, stations and sights around you">
  <img src="docs/pictures/place.png" width="24%" alt="A place with directions, photos, address and hours">
  <img src="docs/pictures/directions.png" width="24%" alt="Directions with the time by car, motorbike, metro, cycle and on foot">
  <img src="docs/pictures/guidance.png" width="24%" alt="Guidance with the next turn, the speed limit and the arrival time">
</p>

## What it does

- **Finds things the way you say them,** and shows what is near you first: "cafes within 5 minutes walk of a metro", "pharmacy open now".
- **Takes you there** by car, motorbike, metro, cycle or on foot, with a natural voice, lanes, speed limits and a new way in under a second.
- **Works offline** for a country, a city, or a shape you draw with a finger. Search, directions and guidance need no internet then.
- **Plans trips** day by day with opening hours, bookings, shared money, a film and a printed book.
- **Knows what is around you:** weather, rain radar, air, warnings, sun and shade, stations floor by floor, street photos, chargers, cool places.
- **Keeps you safe:** walk with me, share your way sealed, help now, a call that is none.
- **Does much more:** diary, hiking, cycling, posters, games, tools. All 272 features are in [docs/features.md](docs/features.md).

## Get it

Open [Releases](https://github.com/qa-p1/yfgo/releases) and take the file for your system.

- **iPhone and iPad:** `yfgo-<version>-ios-unsigned.ipa`. It is not signed, so it goes on with LiveContainer, SideStore, AltStore or Sideloadly.
- **Android:** `android-arm64.apk` for nearly every phone, `arm32` for old ones, `x64` for Chromebooks.
- **Windows:** `windows-setup.exe`, or `windows-portable.zip` that needs no installing.
- **macOS:** the `dmg`. The first time, allow it under System Settings, Privacy and Security.
- **Linux:** the `AppImage` or the `deb`.

## How it works

The map of the whole world is built once a month from open data and lies as plain files beside this repository. The app reads only the pieces
it needs, or a whole region when you save one. Search, routes and guidance are worked out on your device by a core in Rust; the pages are
Flutter. More in [docs/architecture.md](docs/architecture.md).

Some things need live answers, such as weather or departures. They come from open services without a key, all named in
[docs/sources.md](docs/sources.md). A few more, such as live traffic, work when you add your own free key.

## Privacy

No account and no analytics. Your places, trips and diary stay on your devices. The app shows a live list of every server it
asked, and one switch stops them all.

## Build it

You need Flutter 3.50 and Rust 1.97.

```sh
flutter pub get
flutter run
```

`YFGO_FAKE=1 flutter run` starts it on recorded answers and a small test region, without the net. The rules for working on it are in
[AGENTS.md](AGENTS.md).

## Where things are

- `docs/`: what it does, how it is built, and the plan
- `prototype/`: every screen as pictures and as a page that can be used
- `reference/`: tested code to start from
- `packages/yf_kit/`: the look that all yf apps share

## The yf series

yfdm (downloads), yfmp (music), yfme (your own chat with yourself), yfph (your phone as hardware), yfvp (videos) and yfgo.

## Licence

MIT. Map data is from OpenStreetMap contributors (ODbL) and others, see [docs/sources.md](docs/sources.md).
