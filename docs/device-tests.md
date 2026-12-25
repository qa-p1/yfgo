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
- **D3, music.** Play music from another app and drive. Seen: the music gets quieter under each sentence and then loud again.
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
