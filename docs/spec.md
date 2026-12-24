# yfgo: what it is and how good it must be

What yfgo has to be for a person, with the rules and numbers that decide whether it is. Every feature is listed in
`features.md`. This document is about the few things that matter in all of them.

## In one paragraph

yfgo is one map app that does everything a map can, on open data. It feels like Google Maps or Apple Maps from the first
minute: a map, one search field, a place card, directions, guidance. It is as smart as they are about where you are and what
you mean. It works without internet in a country, a city or a hand drawn shape. Everything else waits quietly where it is
useful, so a person still meets something new after three weeks.

## The ten everyday jobs

These are done with the fewest taps, one hand, no reading. The count starts on the map with the app open. A test drives each
one and counts.

1. **Find a place by name and see it:** tap the field, type, tap the result. 2 taps and the word.
2. **Go home:** the chip "Home, 24 min" on the map, then Start. 2 taps.
3. **Directions to a place in view:** tap it, Directions, Start. 3 taps.
4. **Something near, open now:** a chip under the field. 1 tap.
5. **Change car to metro or walk:** 1 tap in Directions, times seen for all before the tap.
6. **Add a stop on the way while driving:** 2 taps, sorted by the minutes it really adds.
7. **Save a place:** 1 tap on the card, and it asks nothing.
8. **Share where a place is:** 2 taps.
9. **Save this area for offline:** 2 taps from the map's own menu, with the size seen before the second.
10. **Where am I, which way do I look:** the round button, once and twice.

Back always goes to what was there before, with the same words in the field and the same place of the list.

## The sheet over the map

It is on every phone page, so it decides how the app feels. The finished widget is in `reference/sheet`.

- It rests at three places: low, half and full. Low ends exactly after the head, so the field with its chips, the name of a
  place, or the two ends of a route are seen whole above the bottom bar. Nothing is ever cut.
- It follows the finger to the pixel from anywhere on it. Below full, a pull moves the sheet. At full, the list scrolls, and a
  pull down from the top of the list takes the sheet along again, in the same pull.
- A flick goes one place on. A moving sheet can be caught.
- Search opens it fully. The field stands at the top, the results start under it, and the keyboard covers neither the field
  nor the first three results. This is so on the smallest phone, and also when the keyboard has a row of suggestions.
- A pull on the list, a tap on the map and the return key close the keyboard. What was typed stays.
- Turning the phone, larger text, a call bar, a fold or a new head leave it at its place.
- The map's middle, the buttons and the credit line stand above the sheet and move with it.
- Sideways and on tablets and computers there is a side panel instead, 390 px wide.

## Smart search

### How results are put in order

Each result gets a score from 0 to 1 on the device. The numbers are the start; a test set of 300 searches in ten cities
(`test/data/searches.json`, made in S5) tunes them, and the set may only get better.

- **Words, 0.46.** Same name 1. Starts with it 0.92. A word in it starts with it 0.8. Else how alike the words are, by the
  letters that must change, by sound, and in other scripts.
- **Near, 0.22.** `exp(-distance / reach)`. Reach by kind: cafe, food, shop, cash 1.5 km; pharmacy, fuel, park 2.5 km; museum,
  market, hospital 6 km; sights 12 km; areas, stations and airports 25 km.
- **Known, 0.18.** Page views of its Wikipedia pages, from QRank, as a logarithm. Without one, how complete its data is.
- **You, 0.09.** Saved, visited, searched before, with newer ones worth more. Only on the device, and it can be switched off.
- **Now, 0.05.** Open at the time of arrival, and fitting the hour: breakfast in the morning, a chemist at night.
- **Less for noise.** Bus stops, gates, parking rows and offices inside something larger lose 0.15 unless asked for.

### What must always be true

1. The point to rank from is the person, while they are on the screen. Else it is the middle of the map. "in", "near", "at"
   and a named city move it.
2. What is more than 150 km away stands in one closed row, "Somewhere else", under what is here.
3. Something far away leads only if its name is exactly what was typed and it is among the most known names on earth, and
   nothing here has that name. "paris" leads with Paris. "lodi" in Delhi leads with Lodhi Garden. "central park" leads with
   the one in Connaught Place and keeps New York in the closed row.
4. A chain takes one row, with the nearest branch that is open first, and the count of the others.
5. A kind comes up while it is typed: "ch" gives chemists and chai as one row each that opens to all of them on the map.
6. One wrong letter in four is fine, also in the first one. "conaught plase" is Connaught Place.
7. Everyday words of the place work: chai, dawai, petrol pump, mandir, kirana. They are in one word list per language.
8. Results that come later from the internet are added below. Nothing that is seen moves.
9. After the map is moved, "Search this area" is there. It never searches again by itself.
10. No result is no dead end: it offers the nearest spelling, a wider area, and "Add this place".
11. Holding a result says why it is there, in one line.
12. A sentence works: "cafes within 5 minutes walk of a metro", "pharmacy open now on my way home". The app shows what it
    understood as chips that can be taken away one by one.

### Cases that are tests

Standing at 28.63165, 77.21795 in Connaught Place, with the Delhi test region:

- "park" gives five parks within 3 km and none outside India.
- "delhi" gives the city first, then the railway stations. "new york" leads with New York.
- "starbucks" gives one row with the nearest first. "chai" gives cafes and tea stalls.
- "india gate", "indai gate" and "इंडिया गेट" give India Gate first.
- "coffee near khan market" ranks from Khan Market. After moving the map to Jaipur, "fort" gives the forts of Jaipur.
- "28.6129, 77.2295", its Plus Code, its DIGIPIN and a pasted Google Maps link open the same place.
- "home" goes home. "where did I park" shows the car. "offline maps" opens that page.

## Smart everywhere else

- **One line, only when it matters.** "Closes at 17:30, you arrive at 17:41." "The metro takes 3 minutes more and you need no
  parking." "It will rain when you get there." Never more than one at a time, never the same one twice in a day.
- **Knows where you go next.** On the device, from the hour, the weekday and the last eight weeks. It is a chip and never opens
  by itself.
- **Guidance talks like a person beside you.** At the right moment for the speed, with a landmark where there is a good one,
  and silent when the way is clear.
- **It learns, and can forget.** One page shows everything it learnt, and one button forgets it.

## Quick and smooth

Measured on a phone of the middle class from three years ago, by `integration_test/speed_test.dart` in every build. On CI the
numbers are compared with the last build, and more than 10 percent worse fails.

- **Open:** map of where you are, seen and movable, in under 1 s, also offline.
- **Search:** first results 50 ms after a letter, offline, in a region of 5 million places.
- **Frames:** 120 a second where the screen has them, never under 60 while the map or a sheet moves. No single frame over
  16 ms in the ten everyday jobs.
- **Routes:** 10 km in 150 ms, 300 km in 1.5 s, across a country in 6 s. A new way after a wrong turn in under 1 s.
- **Memory:** under 350 MB with the map, under 250 MB in guidance with the screen off.
- **Battery:** an hour of guidance with the screen on takes at most 8 percent, recording a walk at most 1 percent an hour.
- **Size:** the app is under 60 MB to install. Delhi with search and routes is about 70 MB.

How it stays so: the map draws only when something changes, sheets are moved and not laid out, lists build only what is seen,
data is read from files mapped into memory, the location is asked for as rarely as the speed allows, and pages load only
when they are opened.

## Many features, and still calm

- The map has one field, one row of chips, and three round buttons. Nothing is ever added there.
- A feature is reached where it is needed: shade in a walking route on a hot day, parking when the car stops, the last train
  when it is late. All of them are also in Tools and in search.
- One small card, at most every third day, shows one thing the person has not met and could use now. It can be switched off.
- Settings are searchable, each has a good value already, and nothing must be set before the first use. The first start asks for
  one thing only: the location, at the moment the round button is tapped.

## Not part of yfgo

- No live traffic of our own, because nobody gives it away. With the person's own free TomTom key it is there.
- No star ratings copied from others. Reviews are the open ones of Mangrove, and the person's own.
- No CarPlay in the free build, because Apple gives that right only on request. The car screen on the phone is made for it, and
  the code is ready behind a build flag.
