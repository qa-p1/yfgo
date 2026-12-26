**yfgo 1.0.0, built again to try.** It stands beside the first draft of 1.0.0, which is unchanged. Both can go over each other, and "About yfgo"
in the settings says which one is installed.

## What is new against the first draft

- **Far places come at once.** The map of a city that this device has never seen took 17 to over 30 seconds on a weak line after zooming in, now 2
  to 4. On a good one it is about a second. Shops of a big city are there after a few seconds, lists and transit no longer wait for the whole city.
- **Addresses anywhere:** every point on earth has its street and number, written as people there write it.
- **The point that shows where you are** no longer stands still after a drive, and is exact again while the diary runs.
- **iPhone:** music is loud again after each spoken turn, saved maps stay out of iCloud, a map that is loading keeps the screen on.
- **Android:** a drive that begins while a map is loading keeps its place with the screen off.
- **Recordings of a whole day** keep their way, and the screen stays on in guidance after a ticket was shown.
- **Honest words:** "No connection" is only said when there is none.

## Which file

- **iPhone, iPad:** `ios-unsigned.ipa`, for LiveContainer, SideStore, AltStore or Sideloadly
- **Android:** `android-arm64.apk` for nearly every phone, `arm32` for old ones, `x64` for Chromebooks
- **Windows:** `windows-setup.exe`, or `windows-portable.zip` without installing
- **macOS:** the `dmg` (macOS 14.3 or newer). The first time, allow it under System Settings, Privacy and Security
- **Linux:** `AppImage` or `deb`

The numbers were measured with the code of the app over a line that was made slow, not on a phone. `docs/findings.md` says how.
