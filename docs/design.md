# yfgo: how it looks and moves

The look is finished. It is the prototype in `prototype/`, and its parts are in `packages/yf_kit`. Building a screen means
putting kit parts together until it matches its picture.

- `prototype/source/`: the prototype as a page. Run `python3 -m http.server -d prototype/source` and open it. Wide windows have
  a switch for phone and computer.
- `prototype/screens/`: every screen as a picture. Names begin with `phone` or `pc`, and end with `dark` for the dark ones.
- `packages/yf_kit/README.md`: every component and when to use it.

## The idea

**The map is the page.** Everything else is a calm sheet over it. Big narrow headlines, quiet cards, one strong button. The
accent colour means one thing: you and your way. It is used for the route, the arrow, the main button and what is chosen.

## Setup

```dart
MaterialApp.router(theme: lookOf(yfgoLight), darkTheme: lookOf(yfgoDark));
```

The font is Bricolage Grotesque from the kit, also on the map (made into glyph files in F5). Icons are Phosphor, from the kit.

## Colours

They are in `lib/core/ui/colours.dart`, the same black and white as yfvp, and never written anywhere else.

- **Page** light `#ECEDEE`, dark `#0B0C0D`. **Card** `#FFFFFF`, `#17191B`. **Field in a card** `#F6F6F7`, `#232629`.
- **Text** `#121416`, `#F2F4F6`. **Second line** `#55595E`, `#A8AEB4`. **Decoration only** `#8F9499`, `#6A7076`.
  **Lines** `#D9DCDF`, `#30343A`.
- **Accent, black and white** `#16181B`, `#F2F4F6`. **On it** `#FFFFFF`, `#121416`. **Soft** `#E2E5E8`, `#33383D`. **As text** the
  accent itself.
- **Warning** `#9A4600` on `#FFE7CE`, dark `#FFB36B` on `#472A12`.

Black and white is how yfgo looks at first, so the map is the only colour there is. "Colours and icon" also offers these three,
which change only the accent, as the person's own choice:

- **Coral** accent `#D93A22` / `#FF7F69`, on it `#FFFFFF` / `#3B0C03`, soft `#FFE3DD` / `#54201A`, text `#AC2A15` / `#FFB9AC`.
- **Leaf** `#0C7A4B` / `#5DD69A`, `#FFFFFF` / `#00301A`, `#D3F1E0` / `#134331`, `#075C37` / `#A5ECC8`.
- **Lime** `#1A2410` / `#CFF24F`, `#D8FA62` / `#1C2700`, `#E3F6A5` / `#36451A`, `#40540A` / `#DDF58F`.

The way and the point where you are follow the map, not the pages: black with a white edge on a light look, white with a dark edge on
a dark one. Names of streets are drawn under the way, so they never cut a hole into it. After sunset the pages turn dark together with
the map, unless the person chose light or dark. The map's own colours are in `prototype/source/mapstyle.js`, one list for each of the eight looks. Move them to
`lib/map/looks/` as they are.

## The icon

`assets/icon/icon.svg`, the road. The needle and the pin (`option-b`, `option-c`) can be chosen inside the app where the system
allows other icons.

## Pages on a phone

- **Map:** weather and air top left, layers and compass top right, the round "where am I" button above the sheet. The sheet at
  low: the field with the microphone, and one row of chips that starts with where the person goes next.
- **Bottom bar:** map, around, saved, trips, you. Icons only, with labels for screen readers.
- **Place:** name, name in the local script, kind and distance, open or not. Then Directions, Save, Share, Call. Then the facts.
- **Directions:** from and to, the kinds of travel with their times, up to three ways with one reason each, then the steps.
- **Guidance:** the next turn on top in the accent colour, the speed and limit left, arrival below. Nothing else.
- **Tools:** each one lives on the map while its page is open and leaves nothing behind.

## On a computer

A rail with icons, a panel of 390 px, the map, and details on the right when the window is wide. Keys for everything, Ctrl K for
one field that finds places, pages and tools. Files can be dropped anywhere.

## Motion

- Whatever a finger moves follows it exactly. What it lets go of moves on with the same speed, on a spring that does not swing.
- The camera flies less than 700 ms for near places, and jumps with a fade for far ones.
- Nothing else moves by itself, except rain, trains and you. With "reduce motion" on, things fade in 120 ms.
- One small knock when a sheet rests, a stop snaps, or a turn is near.

## Every screen

- Works at 320 px wide, sideways, with text 1.6 times as large, and read aloud.
- Nothing to tap is under 44 px, and the important things are in the lower half.
- Loading shows the shape of what comes, not a spinner. Offline and empty say what to do next.
- Credits: "© OpenStreetMap" is always readable on the map. A tap shows all sources.
