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
MaterialApp.router(theme: yfTheme(YfBrand.yfgo.light), darkTheme: yfTheme(YfBrand.yfgo.dark));
```

The font is Bricolage Grotesque from the kit, also on the map (made into glyph files in F5). Icons are Phosphor, from the kit.

## Colours

They are in `YfBrand.yfgo`, and never written anywhere else.

- **Page** light `#EFF1F4`, dark `#12161C`. **Card** `#FFFFFF`, `#1C222B`. **Field in a card** `#F2F4F7`, `#29313C`.
- **Text** `#151B23`, `#EDF1F6`. **Second line** `#58636F`, `#A9B4C1`. **Decoration only** `#9AA5B1`, `#616D7B`.
  **Lines** `#DFE4E9`, `#38424F`.
- **Accent, Sky** `#0B79B5`, `#6EC6F5`. **On it** `#FFFFFF`, `#00293F`. **Soft** `#D5EDFA`, `#123E55`. **As text** `#075A88`,
  `#B1E0F9`.
- **Warning** `#94490A` on `#FFEBD2`, dark `#FFB770` on `#452C13`.

Sky is the colour of yfgo and what everybody sees at first. "Colours and icon" also offers these three, as the person's own choice:

- **Coral** accent `#D93A22` / `#FF7F69`, on it `#FFFFFF` / `#3B0C03`, soft `#FFE3DD` / `#54201A`, text `#AC2A15` / `#FFB9AC`.
- **Leaf** `#0C7A4B` / `#5DD69A`, `#FFFFFF` / `#00301A`, `#D3F1E0` / `#134331`, `#075C37` / `#A5ECC8`.
- **Lime** `#1A2410` / `#CFF24F`, `#D8FA62` / `#1C2700`, `#E3F6A5` / `#36451A`, `#40540A` / `#DDF58F`.

Water on the map is much paler than the way, and the way always has a white edge (dark in the dark looks), so the two blues are never
mixed up. The map's own colours are in `prototype/source/mapstyle.js`, one list for each of the eight looks. Move them to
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
