# P: hours

## P2 hours, commit 547c694

- `hours.rs` reads `opening_hours`, tidies texts that people wrote, and says open, closed, how long still, each day, and what to
  take care of. Holidays of 122 countries from a list, and feasts for about 60 with our own.
- 3,512 of 3,518 different real texts from the planet file could be read. 6 could not, and give an error, so show the text itself.
- Next: feasts that follow the sight of the moon can be a day off. They come back as "maybe", so say so on the screen.

## P1, P3 and P4 the place page, last commit 5d04211

- `/place` takes a `Spot`. A tap on a sign opens it, a long press drops a pin with its address and codes. Hours with holidays, best time by sun
  and hours, photos, street photos, the story read out, reviews, notes and photos of your own, similar places, sharing as card, link, code and
  words, `/scan` with the camera on Android, iOS and macOS.
- Each fact has its source and date behind one tap, and what is not known is said.
- Gaps: entrances (place-9) are not in the world files. Sending by touch (together-7) is not built. Commons, Wikipedia, Panoramax and Mangrove
  were only asked through answers in `test/data/answers`.
- Changes to one place wait for one another, so a note and a tap at the same moment both stay. A note is not put back to the old words while it is
  being written down.
