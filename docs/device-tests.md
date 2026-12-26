# Checks on real devices

What could not be tried without a device, as exact steps. Each entry: the task, the device, the steps, what must be seen.
## Driving

- **D1, Android, screen locked.** Start guidance to a place 2 km away, lock the screen, go for a drive or play a drive with a mock location
  app. Seen: a lasting notice with the arrival, the voice goes on, the notice is gone after "Stop".
- **D1, Android, app closed.** Start guidance, close yfgo from the list of apps, wait a minute, open it. Seen: the guidance goes on where
  the car is, without asking.
- **D1, iPhone, screen locked.** The same drive. Seen: the blue sign of location in use, the voice goes on for 10 minutes.
- **D1, frames.** Android with "Profile HWUI rendering" as bars, a drive through a town in the tilted view. Seen: no bar above the green
  line for more than a moment.
- **D3, natural voice.** Voice, "Natural", load it (128 MB), press each of the ten voices. Seen: speech in the language of the app starts
  within a second of a tap; with a turn in 50 m the sentence is still in time. Then remove it. Seen: the system voice speaks again.
- **D3, music.** Play music from another app and drive. Seen: the music gets quieter under each sentence and then loud again, also after a knock and
  after the microphone was used.
- **D1, Android, map and drive.** Start a region of 500 MB, then a guidance, lock the screen and drive on until the region is there. Seen: the turns
  go on all the time, and the notice shows the turn and not the map.
- **D1, screen.** In guidance open a ticket or "Show the driver" and close it. Seen: the screen stays on for the rest of the drive.
- **D4, parked by itself, Android.** Pair the phone with a car or a speaker, choose it under Your car, drive, switch it off. Seen: a pin
  "Parked here" at that place. The iPhone has no such signal for apps, there the end of guidance sets the pin.
- **D4, camera.** Guidance, "Camera". Seen: the picture of the camera with the arrow of the next turn on the street. Record ten seconds,
  find it under recordings, delete it. Seen: the file is gone.
- **D4, head-up.** Night, phone below the windscreen, "On the windscreen". Seen: the mirrored turn can be read in the glass.

## Walking

- **W1, knocks.** Walk with the phone in the pocket and the screen off, "Knocks" on. Seen: one knock before a left turn, two before a
  right one, one long for a wrong way and at the end. On the iPhone all knocks have one length, a long one is two that touch.
- **W1, step length.** Walk 500 m with location on, then look at Walking. Seen: a length of a step between 60 and 90 cm.
- **W2, arrow.** Open the arrow to a place 300 m away and turn around on the spot. Seen: the arrow stays on the place, the phone knocks
  once when it points right.
- **W2, guide.** Start "Tell me what is here", screen off, walk through an old town. Seen: a story only when standing or walking slowly.

## Cycling

- **Long ride.** Record two hours with "Spare the battery" for days on one charge, the screen off. Seen: the line follows the way with a place each minute
  or each 25 m, and no straight line over the hills.
- **Diary, iPhone.** Diary on, "Always" allowed, yfgo in the back, walk a kilometre, sit for ten minutes, walk on. Seen: both walks are in the day.
- **B1, record.** Record a ride of 20 minutes with the screen off. Seen: a line without holes, the climb within 20 percent of a known one.
- **B1, app closed.** Close the app while it records and open it after a minute. Seen: the record goes on, the hole is a straight line.
- **B1, sensors.** Wake a heart strap, a cadence sensor and a power meter with Bluetooth, open Sensors, choose each. Seen: values within
  one second, and in the saved FIT file.

## Trains and buses

- **T1, wake me.** Ride with "Wake me" on, lock the phone, sound off. Seen: it rings and knocks one stop before, also on silent on
  Android; on the iPhone silent mode keeps the notice quiet unless time sensitive notices are allowed.
- **T1, tickets.** Add a ticket with the camera from paper, from a picture and from a PDF. Seen: a gate reads the code from the screen.

## Files and shortcuts

- **G7, open from other apps.** Send a GPX, a KMZ and a FIT file to yfgo from mail and from the files app, with yfgo closed and with it
  open. Seen: the way on the map each time.
- **G6, Android.** Hold the icon. Seen: Take me home, My car, Leaves near me, Search. "Take me home" starts guidance at once, or asks for
  home the first time.
- **G6, iPhone.** Say "Take me home with yfgo". Seen: the app opens and guidance starts. The five shortcuts are in the Shortcuts app.
- **G2, time to leave.** Plan a trip for in 20 minutes, put the phone away, start it again. Seen: the notice comes at the planned moment.

## The car

- **D5, Android Auto.** On the phone: Android Auto, tap its version ten times, developer settings, "Unknown sources" on. Connect the car, or
  the desktop head unit of the Android tools. Open yfgo there. Seen: the map with the place of the car. "Where to?", Home. Seen: the way
  on the map, the next turn with its sign, the voice from the speakers of the car, arrival and what is left. "Quiet", then "End".
- **D5, without the phone.** Close yfgo on the phone first, then open it in the car. Seen: the same, without touching the phone.
- **D5, assistant.** Say "Navigate to India Gate with yfgo". Seen: guidance starts.
- **D1, window swiped away.** Start guidance, swipe yfgo out of the list of apps. Seen: the notice stays and the voice goes on. Open yfgo.
  Seen: the guidance as it runs.

## The map, search and places

- **M1, far city.** Mobile data, a city that was never opened on this phone. Zoom from the world into it with two fingers. Seen: its streets within a
  few seconds, its best known shops soon after, and never an empty map that waits for a touch.
- **M2, the point after a drive.** End a guidance or leave the compass, go fifty metres. Seen: the point comes along. Refuse the location, allow it in the
  settings of the phone, come back. Seen: the point is there without a tap.
- **M2, hands.** Double tap, hold and slide with one thumb. Seen: the map zooms and does not move away. Two fingers turn and tilt without
  zooming by accident. Settings of the map, "Zoom at the right edge" on, slide there. Seen: zoom, and the list under it does not move.
- **M2, compass.** Stand still, tap the round button twice. Seen: the map turns the way you look and stays quiet. Refuse the location once, then for
  good, then switch it off. Seen: one calm sentence each time, and a button to the settings for the last two.
- **M4, find-16.** "What is that over there?", point the phone at a known tower. Seen: its name within a second.
- **S5, voice.** Hold the microphone with the model loaded and without. Seen: the words in the field, also with no connection.
- **S5, picture.** Share a screenshot with an address to yfgo. Seen: the place.
- **P4, code.** Share a place as a code, scan it with a second phone in flight mode. Seen: the same place.
- **P3, camera.** Add a photo to a place. Seen: it is there after a restart, and nobody asked for it on the internet.

## Offline maps

- **O3, background.** Start a region of 500 MB, lock the phone for ten minutes. Seen: a notice with the progress, and it went on. Kill the app, open it.
  Seen: it goes on where it was.
- **O3, area by itself.** New install, location allowed, Wi-Fi with a limit of 0.5 Mbit/s. Seen: after a while one line "The area around you" in
  Offline maps, and the map never waits for it. With mobile data only: nothing is loaded.
- **O3, iPhone.** Start a region of 500 MB and leave the phone alone. Seen: the screen stays on until it is there. Look at a message for twenty seconds
  and come back. Seen: it went on.
- **O3, iPhone, iCloud.** Settings, your name, iCloud, Storage, Backups. Seen: yfgo with some megabytes there, however large the saved maps are.
- **O4, night.** Charger and Wi-Fi over night with an old region. Seen: the date of the region is new in the morning.
- **O5, hand to hand.** Two phones in one Wi-Fi without internet, "Give it to a friend", scan. Seen: the region works on the second one.
- **O5, card.** Android with a memory card: add its folder, move a region. Seen: the map works, and says calmly when the card is out.

## Reminders by place

- Make a reminder for a pharmacy, lock the phone, and walk past one. It rings within 150 m, once.
- The same after yfgo was closed by the system.

## Trips and smoothness

- Add a real boarding pass, a hotel mail as PDF and a train ticket: day, times and code are read, and a wrong one can be corrected.
- Pull the sheet up and down for half a minute over a dense city: it stays at the rate of the screen, and the map does not jump.
- Open a place: the turn around it is smooth. Touch the map: it stops at once.
- Go through the five places of the bottom bar quickly.

## Impatient fingers

- Tap "Keep it", "Remove" and "Back" twice, as quickly as you can, on a trip, a list, a reminder and a car. One thing is kept, one page
  closes, and the app never stands without a page.
- Switch on "Air now", and go from a street out to the whole world and back: one smooth colour, no spots and no circles.

## Widgets, watch and signs

- Android: hold an empty place of the home screen, Widgets, yfgo. Put all four there, open yfgo once and leave it. Seen: the way home, the first list,
  the small map. A tap on a row opens it.
- Voice, "Turns on the watch and the lock screen" on, phone locked, walk or drive. Seen: a notice at each turn on the phone and on a paired watch.
- Read a sign, photo of a sign in another language. Seen: its words, "Load it" once, then the same in your language, also in flight mode after that.
