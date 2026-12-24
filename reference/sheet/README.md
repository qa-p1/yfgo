# The sheet over the map

The Flutter widget that every map page of the phone app uses. Move `lib/map_sheet.dart` to
`lib/core/sheet/map_sheet.dart` and its test along with it, and build no other sheet over the map.

- **One number, not a height.** Its place is 0 for low, 1 for half, 2 for full. Heights are worked out in every layout, so
  turning the phone, larger text, a new head or the keyboard cannot leave it broken.
- **Low ends after the head.** The search field with its chips, or the name of a place, is seen whole. Nothing is cut in half.
- **One recogniser.** A pull anywhere on it moves the sheet, then the list, and back, in the same pull.
- **It can be caught** while it moves, and a flick goes one place on.
- **The keyboard** opens it fully first, so the field and the first results are always seen. A pull closes the keyboard.
- **Smooth:** it is painted once and only moved. Nothing is laid out while a finger moves it.

`flutter test` runs nine tests. One of them makes 500 careless pulls, with fingers that come too early, calls from
outside and cancelled touches, and checks after each rest that the head is whole.
