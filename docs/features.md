# yfgo: every feature

What yfgo does, feature by feature. Each has a number, what a person gets, how it works, and whether it works offline.
`docs/plan.md` says which task builds which numbers. All of them are part of release 1.0.0.

A feature is done when a person can do exactly what its first sentence says, in the real app, on every system where the
hardware for it exists, and a test named after its number proves the logic behind it. "Offline" means that it is tested with
the "Only offline" switch on.

## map: The map

- [x] **map-1 Eight looks.** Calm, Bright, Night, Satellite, Paper, Ink, Metro and High contrast. Night comes by itself at sunset. *How:* One style builder makes each look from a list of colours. Sunset is worked out on the device from place and date. Offline. In the prototype: `sheet:looks`.
- [x] **map-2 3D buildings.** Tilt with two fingers and the city stands up, with real heights where they are known. *How:* Building heights from the map tiles; levels times 3.2 m where only levels are known. Offline. In the prototype: `three`.
- [x] **map-3 Real shadows.** Slide the time of day and see where the shade falls, today or on any date. *How:* Sun position on the device. Each building outline is moved by height divided by the tangent of the sun, and joined to its own outline. Offline. In the prototype: `tool:sun`.
- [x] **map-4 3D mountains.** Hills rise when you tilt, with contour lines and soft shading. *How:* Height tiles (Mapterhorn) as terrain source, saved with a region when chosen. Offline, and better online.
- [x] **map-5 Layers.** Turn on cycle paths, trails, metro, rain, air, snow, sea marks, railways, borders or house numbers. Each one is one tap, and they stay on. *How:* Every layer is a source plus style layers in a registry, so a new one is one file. Offline, and better online. In the prototype: `sheet:layers`.
- [x] **map-6 Places inside buildings.** Malls, stations and airports show each floor, with a floor switch. *How:* OpenStreetMap indoor data, asked for one building when its place is opened, and kept for 30 days. Online first.
- [x] **map-7 Names in your language.** Every name in your language, in the local one, or both at once. *How:* name:xx, then name, then a letter by letter transcription made on the device. Offline. In the prototype: `sheet:looks`.
- [x] **map-8 Bigger words.** Make map text up to twice as large without zooming. *How:* A factor on every text size of the style, tied to the system text size at first. Offline. In the prototype: `sheet:looks`.
- [x] **map-9 Hide what you do not need.** Switch off kinds of places, such as shops or bus stops, for a quieter map. *How:* A filter on the kind of a place, kept in settings. Offline. In the prototype: `sheet:layers`.
- [x] **map-10 One finger zoom.** Double tap, hold and slide to zoom with a thumb. *How:* Own gesture recogniser over the map view. Offline.
- [x] **map-11 Swipe the edge.** Slide along the right edge to zoom while the other hand holds a bag. *How:* A 24 px strip, off by default, switched on in settings. Offline.
- [x] **map-12 Compare two maps.** Split the screen and drag the line: map against satellite, or two dates. *How:* Two map views with one camera. Offline, and better online. In the prototype: `tool:compare`.
- [x] **map-13 Time machine.** Go back through the years and see the borders, streets and names of then. *How:* OpenHistoricalMap vector tiles, filtered by start and end date. Online.
- [x] **map-14 Follow me.** Tap once to centre, twice to turn the map the way you look, three times for a tilted view. *How:* Location and compass streams joined with a small filter that ends the shaking. Offline. In the prototype: `follow`.
- [x] **map-15 Never lost offscreen.** Pan away and a small arrow at the edge still points to you and to your target. *How:* Bearing from the screen centre, placed on the edge of the visible part. Offline.

## smart: It thinks along

- [x] **smart-1 Knows where you are.** Type "park" in Delhi and you get parks around you, not one in another country. *How:* Score of a result = how well the words fit, how near it is for its kind, how known it is, what you do often, and the hour. A cafe fades after 1.5 km, a famous sight after 40 km. Offline. In the prototype: `ask:park`.
- [x] **smart-2 Far away only if you mean it.** Places with the same name in other countries wait in one closed row, "Somewhere else". They come up only for a famous name or when nothing here fits. *How:* A result further than 150 km may stand above a near one only if the name fits fully and the place is world known. Offline. In the prototype: `ask:delhi`.
- [x] **smart-3 Look around another city.** Move the map to Jaipur, or write "cafe in Jaipur", and search works as if you stood there. *How:* The point to rank from is your place while it is on screen, else the middle of the map. "in", "near" and "at" move it. Offline. In the prototype: `ask:coffee near Khan Market`.
- [x] **smart-4 Finishes your words.** Two letters are often enough. What you type grows into places, kinds and streets. *How:* Start-of-word index on the device; the list is ready before the next letter. Offline. In the prototype: `ask:jan`.
- [x] **smart-5 Speaks the way you do.** chai, dawai, petrol pump, mandir, kirana. Mixed languages are fine. *How:* A word list for each language and its everyday spelling, open for everyone to improve. Offline. In the prototype: `ask:chai`.
- [x] **smart-6 One row for a chain.** Nine branches of the same cafe take one row, with the nearest first. *How:* Same name and kind are joined; the row opens to all of them. Offline. In the prototype: `ask:starbucks`.
- [x] **smart-7 Search this area.** Move the map while results are open and one tap searches again there. *How:* The button comes after the map moved by more than a third of the screen. Offline. In the prototype: `ask:museum`.
- [x] **smart-8 Knows where you go next.** At five it shows the way home with the time, before you ask. *How:* Your own trips by weekday and hour, on the device. One card at most. Offline. In the prototype: `go:map`.
- [x] **smart-9 Warns before you go.** "Closes at 17:30, you arrive at 17:41", with something open close by. *How:* Hours compared with the arrival, for every route. Offline. In the prototype: `route:Agrasen ki Baoli:walk`.
- [x] **smart-10 Says which way is wiser.** "The metro takes 3 minutes more and you need no parking." One line, only if it matters. *How:* The kinds of travel are compared by time, money, parking, heat, rain and air. Offline. In the prototype: `route:Khan Market:car`.
- [x] **smart-11 Knows the hour.** Breakfast in the morning, chemists that are open at night, no parks after dark. *How:* Kind and hour change the score a little, and closed places go down. Offline.
- [x] **smart-12 The same place once.** Three sources, one card. *How:* Places of OpenStreetMap, Overture and Wikidata are joined by distance, name and phone, once, when the region is built. Offline.
- [x] **smart-13 Famous things are bigger.** The sights that matter stand out on the map before the hundredth shop. *How:* Public Wikipedia page views (QRank) and size decide which name shows first. Offline.
- [x] **smart-14 Results stay still.** Better results from the internet come in below, and nothing jumps under your finger. *How:* Rows already on screen keep their place; new ones are added after a pause. Offline, and better online.
- [x] **smart-15 Addresses as people write them.** "Shop 12, 2nd floor, opposite PVR, near gate 4" finds the building. *How:* The parser drops floor and shop, and uses "opposite", "near" and "behind" as hints. Offline.
- [x] **smart-16 Why this?.** Hold a result and it says why it is there. Turn learning off, or forget it all. *How:* The parts of the score in plain words. Offline.

## fast: Quick and smooth

- [ ] **fast-1 Open and ready.** The map of where you are is there in under a second, also with no signal. *How:* The last view is drawn from the device first, everything else comes after. Offline.
- [ ] **fast-2 As smooth as the screen can.** 120 pictures a second on phones that have them, also in 3D. *How:* Drawing in the native map engine, all counting in the background. Offline.
- [ ] **fast-3 Follows the finger.** Every sheet, map and slider moves with you and can be caught in the middle. *How:* Springs that take the speed of the finger; nothing blocks touch. Offline.
- [x] **fast-4 Loads ahead.** The next streets of your route are ready before you get there. *How:* Map pieces along the route and around you are read early. Offline, and better online.
- [ ] **fast-5 Kind to the battery.** An hour of guidance takes only a few percent. *How:* Fewer pictures while you go straight, dark map at night, position by need. Offline.
- [x] **fast-6 Small.** The app is light and the maps are smaller than a film. *How:* Shared pieces are stored once for overlapping regions. Offline.

## find: Finding

- [x] **find-1 One search for everything.** Places, streets, house numbers, categories, coordinates, your own lists, people, settings and tools in one field. *How:* All sources answer at the same time and are ranked together. Results on the device come first, within 50 ms. Offline, and better online. In the prototype: `go:search`.
- [x] **find-2 Typos are fine.** Finds "conaught plase" and names written in other letters. *How:* Search index on the device with three letter pieces, sound keys and transcription. Offline. In the prototype: `ask:conaught plase`.
- [x] **find-3 Ask in your own words.** "Cafes within 5 minutes walk of a metro", "parks bigger than 5 football fields", "pharmacy open now on my way home". *How:* A grammar on the device turns the words into kind, limits, near what, open when and along which route. No language model is needed. Offline. In the prototype: `ask:cafes within 5 min walk of a metro`.
- [x] **find-4 Offline search.** Everything above works in every region you saved. *How:* The index is built on the device while a region is saved, from the map tiles and the places file. Offline. In the prototype: `ask:museum`.
- [x] **find-5 Around me.** A calm page of what is near: open now, for the weather, for the hour, and what you usually need. *How:* Rules over kind, hours, weather and your own history. All on the device. Offline, and better online. In the prototype: `go:around`.
- [x] **find-6 Along the way.** Fuel, food or a toilet on your route, sorted by the minutes it really adds. *How:* Search in a band around the route, then a route through each of the first 20 results. Offline. In the prototype: `along:cafe`.
- [x] **find-7 Emergency row.** Nearest hospital, police, pharmacy, toilet, water and cash, always in the same place, always offline. *How:* Fixed kinds from the index with the nearest by real walking time. Offline. In the prototype: `go:near`.
- [x] **find-8 Filters that matter.** Open now, vegetarian, vegan, halal, Jain, wheelchair, outdoor seats, Wi-Fi, cash or card, dogs, quiet, free. *How:* OpenStreetMap tags kept in the index as flags. Offline. In the prototype: `sheet:filters`.
- [x] **find-9 Draw where to look.** Draw a circle with a finger and search only inside it. *How:* Point in shape test over the index. Offline. In the prototype: `tool:lasso`.
- [x] **find-10 Search by picture.** Share a screenshot of an address, a flyer or a chat, and it finds the place. *How:* Text recognition on the device, then the address and phone reader. Offline. In the prototype: `sheet:picture`.
- [x] **find-11 Any link opens here.** Paste or share a Google Maps, Apple Maps, OpenStreetMap, WhatsApp location or geo: link. *How:* One link reader for all formats. Short links are opened once to see where they lead. Offline, and better online. In the prototype: `sheet:paste`.
- [x] **find-12 Every kind of coordinate.** Degrees, minutes, UTM, MGRS, Plus Codes, geohash and DIGIPIN, read and written. *How:* Open algorithms on the device. DIGIPIN is India Post's open grid. Offline. In the prototype: `here`.
- [x] **find-13 Voice search.** Hold the microphone and talk. It works offline. *How:* Speech model on the device; the system one where it is private. Offline. In the prototype: `mic`.
- [x] **find-14 Recent and pinned.** Pin what you search every week. Clear one, or all, or never keep any. *How:* Kept only on this device and your own others. Offline. In the prototype: `go:search`.
- [x] **find-15 Say it to find it.** Rename any place to what you call it: "mum", "the good dosa". *How:* Own names are part of the index and rank first. Offline.
- [x] **find-16 What is that over there?.** Point the phone and tap: it names the hill, tower or street you look at. *How:* Compass and position, then the first tall or named thing along that line. Offline. In the prototype: `tool:point`.

## place: A place

- [x] **place-1 Everything on one card.** Hours, phone, website, food, payment, height, history, how busy the road is, and how to get in. *How:* OpenStreetMap first, then Overture Places, then Wikidata for facts. Each fact says where it is from. Offline, and better online. In the prototype: `place:India Gate`.
- [x] **place-2 Open now, truly.** Knows holidays, lunch breaks, prayer times and "closes in 20 minutes". Tells you if you would arrive too late. *How:* A full opening_hours reader with public holidays, compared with the time you arrive. Offline. In the prototype: `place:Indian Coffee House`.
- [x] **place-3 See it in 3D.** Each place opens with a slow turn around the real building. *How:* The camera flies around the outline of the place. Offline. In the prototype: `place:Red Fort`.
- [x] **place-4 Photos.** Photos from Wikimedia Commons, your own, and street photos from the pavement. *How:* Commons by Wikidata id and by position; Panoramax for the street. Online.
- [x] **place-5 Street view that is free.** Walk along street photos, with the date of each one. *How:* Panoramax first, Mapillary with a key that a person adds. Online.
- [x] **place-6 Reviews nobody owns.** Read and write open reviews with no company in between. *How:* Mangrove reviews, signed with a key that stays on the device. Online. In the prototype: `place:Saravana Bhavan`.
- [x] **place-7 The story of a place.** Wikipedia in two sentences, then the whole article, offline for saved regions. *How:* Wikipedia summaries by Wikidata id, packed with a region when chosen. Offline, and better online. In the prototype: `place:Agrasen ki Baoli`.
- [x] **place-8 Read it to me.** Hear the story while you look at the building. *How:* Voice made on the device. Offline. In the prototype: `read`.
- [x] **place-9 Entrances.** Takes you to the right door, gate or metro exit, not to the middle of a roof. *How:* Entrance points in OpenStreetMap; the one with the shortest whole trip wins. Offline.
- [x] **place-10 Notes and photos of your own.** Gate code, best table, what you ordered. Only you see it. *How:* Stored beside the place in your own library. Offline. In the prototype: `place:Wenger's`.
- [x] **place-11 Similar nearby.** Others like this one, closer or open longer. *How:* Same kind and shared tags, by walking time. Offline.
- [x] **place-12 Best time to go.** When it is cool, in the shade, open, and the light is right for a photo. *How:* Hours, sun, shadow and the forecast put together. Offline, and better online. In the prototype: `place:Lodhi Garden`.
- [x] **place-13 Share a place.** As a card with a picture, a link that opens in any map app, a code to scan, or plain words. *How:* Links in the geo: and OpenStreetMap form, so nobody needs yfgo. Offline. In the prototype: `sheet:share`.
- [x] **place-14 Call, book, menu.** Straight to the phone, the website or the menu. *How:* Contact tags. Links are opened in the browser, never followed by yfgo. Offline, and better online.

## go: Getting there

- [x] **go-1 Side by side.** Car, motorbike, metro and bus, cycle and walk on one screen, with time, cost, climb and breath of air. *How:* All kinds are worked out at once on the device. Offline. In the prototype: `route:India Gate`.
- [x] **go-2 Three real choices.** Fastest, calmest and shortest, with one line that says why you would take each. *How:* The same graph with different costs, and only shown when they really differ. Offline. In the prototype: `route:India Gate`.
- [x] **go-3 Many stops, best order.** Add up to 25 stops, and it finds the shortest order. Lock the ones that must stay. *How:* Travel times between all, then a nearest start improved by swapping. Exact up to 9 stops. Offline. In the prototype: `tool:stops`.
- [x] **go-4 Drag the line.** Pull the route where you want it and it bends that way. *How:* The point under the finger becomes a silent stop. Offline. In the prototype: `route:Red Fort`.
- [x] **go-5 Avoid what you hate.** Tolls, motorways, ferries, tunnels, unpaved roads, U turns, steep hills, or an area you draw. *How:* Costs on tags, and shapes that block. Offline. In the prototype: `sheet:avoid`.
- [x] **go-6 Leave at, arrive by.** Tells you when to go, and reminds you with time to put shoes on. *How:* Timetable or travel time backwards from the arrival, plus your own usual delay. Offline. In the prototype: `sheet:when`.
- [x] **go-7 Works with no signal.** New routes and new targets without any internet. *How:* Own routing engine over BRouter's open files for the whole planet. Offline.
- [x] **go-8 Instant new route.** Miss a turn and the next one is there in under a second. *How:* The search starts from the old tree, not from nothing. Offline. In the prototype: `drive`.
- [x] **go-9 The last metres.** Shows the gate, the stairs and the side of the road, then switches to walking when you park. *How:* Entrance, side of the road and a second walking route from the parking place. Offline.
- [x] **go-10 Any vehicle.** Set width, height, weight and top speed for a truck, van, bus, auto rickshaw or caravan. *How:* Limits from OpenStreetMap against the size of your vehicle. Offline. In the prototype: `sheet:vehicle`.
- [x] **go-11 What it costs.** Fuel or charge, tolls and parking for each choice. *How:* Distance and climb times your vehicle's use and a price you set. Offline. In the prototype: `route:Humayun's Tomb`.
- [x] **go-12 Compare with a taxi.** A fair price for a taxi or auto here, so you know before you ask. *How:* Fare rules by city in a file anyone can improve. Offline. In the prototype: `tool:fare`.
- [x] **go-13 Send to another device.** Plan on the computer, and the phone already has it. *How:* Your own devices talk to each other directly. Offline, and better online.
- [x] **go-14 Take a file.** Open and save GPX, KML, KMZ, GeoJSON, TCX and FIT. *How:* Readers in the engine; opening one from another app shows it on the map. Offline. In the prototype: `sheet:files`.

## drive: Driving

- [x] **drive-1 Turn by turn.** Big arrow, big words, the next two turns, and a voice that talks at the right moment for your speed. *How:* Instructions from the shape of the crossing, road names and lanes. Offline. In the prototype: `drive`.
- [x] **drive-2 Lanes.** Shows which lanes go your way before you must choose. *How:* turn:lanes tags on the road before a crossing. Offline. In the prototype: `drive`.
- [x] **drive-3 Speed and limit.** Your speed beside the limit. It turns red and can knock softly. *How:* maxspeed tags, with the country's usual limits where a sign is not mapped. Offline. In the prototype: `drive`.
- [x] **drive-4 Cameras, bumps, schools, crossings.** A quiet word before speed cameras, speed bumps, school zones, sharp bends and railway crossings. *How:* Points from OpenStreetMap along the next 800 m. Camera warnings are off where the law forbids them. Offline. In the prototype: `drive`.
- [x] **drive-5 Map match.** You stay on the road, also under a bridge or in a tunnel. *How:* Hidden Markov matching; in a tunnel your last speed carries on. Offline.
- [x] **drive-6 Speak less.** Three levels of talking, and only alerts while music plays. *How:* The voice lowers the music and does not stop it. Offline. In the prototype: `sheet:voice`.
- [x] **drive-7 Voices that sound human.** Natural voices in many languages, made on the device. *How:* Voice model on the device with the system voice as a fallback. Offline. In the prototype: `sheet:voice`.
- [x] **drive-8 Car screen.** A dark screen with four large buttons for a phone in a holder, also sideways. *How:* Own layout above 1.6 wide, at least 72 px for each button. Offline. In the prototype: `car`.
- [x] **drive-9 Android Auto.** The same map and turns on the screen of the car. *How:* Car App Library. CarPlay needs Apple's own yes, so its code is ready behind a switch. Offline.
- [x] **drive-10 Where I parked.** Notices when you leave the car, keeps the place, the floor, a photo and the meter. *How:* Bluetooth of the car going away, or driving that becomes walking. Offline. In the prototype: `tool:parked`.
- [x] **drive-11 Parking near the target.** Car parks and streets where you may stop, with price and walk. *How:* Parking tags in OpenStreetMap. Offline.
- [x] **drive-12 Convoy.** Friends in several cars see each other and wait at the right turn. *How:* Live places between devices with no server. Online. In the prototype: `tool:convoy`.
- [x] **drive-13 Take a break.** After two hours it proposes a nice stop, not just a fuel station. *How:* Viewpoints, cafes and parks within three minutes of the route. Offline.
- [x] **drive-14 Live traffic, with your own key.** Colours on the roads and times that know about jams, if you add a free TomTom key. *How:* TomTom flow tiles with a key that stays on the device. Without one yfgo says that it knows no traffic. Online. In the prototype: `sheet:keys`.
- [x] **drive-15 Learns your roads.** After some trips it knows how long your own way really takes at that hour. *How:* Your own times by street and hour. They never leave your devices. Offline.
- [x] **drive-16 Rain on the way.** Shows where on the route it will rain when you get there. *How:* Forecast at each point for the minute you pass it. Online. In the prototype: `tool:rain`.
- [x] **drive-17 Dash recorder.** Keeps the last minutes of the road on request, with speed and place. *How:* The camera writes a ring of short files; a tap keeps them. Offline.

## walk: Walking

- [x] **walk-1 The shady side.** In summer it takes the side of the street with shade, at this hour. *How:* Shadow shapes over the pavement edges change their cost by the minute. Offline. In the prototype: `route:Lodhi Garden:shade`.
- [x] **walk-2 The lit way home.** At night it prefers lit streets with open shops and people. *How:* lit tags, street kind and opening hours in the cost. Offline. In the prototype: `route:Jangpura:lit`.
- [x] **walk-3 The quiet way.** Parks and small lanes instead of a loud road. *How:* Noise, green and traffic classes that BRouter keeps for every road. Offline. In the prototype: `route:Humayun's Tomb:quiet`.
- [x] **walk-4 No stairs.** For wheels, prams, suitcases and bad knees, with kerbs and lifts. *How:* steps, kerb, incline, width and surface tags with your own limits. Offline. In the prototype: `route:Khan Market:steps`.
- [x] **walk-5 Round trip.** "I have 40 minutes": a loop that starts and ends here, different each time. *How:* Points on a ring of the right size, joined and scored by green, quiet and no repeats. Offline. In the prototype: `tool:loop`.
- [x] **walk-6 Surprise me.** Leads you through streets where you have never been. *How:* The loop maker prefers streets missing in your diary. Offline. In the prototype: `tool:loop`.
- [x] **walk-7 Walking guide.** Put the phone away: it tells you stories as you pass old houses, statues and markets. *How:* Wikipedia and OpenStreetMap facts within 60 m, read aloud once each. Offline. In the prototype: `tool:guide`.
- [x] **walk-8 Just an arrow.** No route, only the direction and the distance, for wandering. *How:* Compass and position. Offline. In the prototype: `tool:arrow`.
- [x] **walk-9 Feel the way.** The phone knocks once for left and twice for right. *How:* Haptics at each turn, for a phone in a pocket. Offline.
- [x] **walk-10 Look through the camera.** Arrows on the street in front of you when you come out of the metro. *How:* ARKit and ARCore with the compass; hidden where the phone cannot do it. Offline.
- [x] **walk-11 Steps, not minutes.** Shows walks in steps or in songs, if you like that more. *How:* Your own step length, learnt from walks. Offline. In the prototype: `sheet:units`.

## bike: Cycling

- [x] **bike-1 Four riders.** City, road, gravel and mountain, each with its own idea of a good way. *How:* BRouter profiles, tuned and named in plain words. Offline. In the prototype: `route:Purana Qila:bike`.
- [x] **bike-2 Height of the ride.** The climb as a picture. Slide along it and a dot runs on the map. *How:* Heights along the route from the height tiles. Offline. In the prototype: `route:Purana Qila:bike`.
- [x] **bike-3 Hard or easy.** Colours for steepness, surface and traffic along the line. *How:* Tags by piece of road. Offline.
- [x] **bike-4 Shared bikes.** Free bikes and free docks in cities that say so. *How:* Open GBFS feeds. Online.
- [x] **bike-5 Repair and air.** Pumps, repair stands, shops and water on the way. *How:* OpenStreetMap kinds in the index. Offline. In the prototype: `ask:bicycle`.
- [x] **bike-6 Ride recorder.** Speed, climb, map and splits, with a pause that comes by itself. *How:* Location in the background, saved every few seconds so nothing is lost. Offline. In the prototype: `tool:record`.
- [x] **bike-7 Heart rate and power.** Joins Bluetooth sensors and writes them into the file. *How:* Standard Bluetooth profiles. Offline.

## transit: Metro, bus and train

- [x] **transit-1 Door to door.** Walk, metro, bus and train as one trip, with the right exit and the right end of the platform. *How:* Transitous (MOTIS) online; saved city timetables on the device offline. Offline, and better online. In the prototype: `route:Jama Masjid:metro`.
- [x] **transit-2 Live departures.** What leaves near you now, sorted by how fast you must walk. *How:* Live data where a city gives it, and it says when it is only the timetable. Offline, and better online. In the prototype: `tool:depart`.
- [x] **transit-3 Metro map.** The whole network as a clean map you can tap, offline. *How:* Lines and stations from OpenStreetMap, drawn by a style of its own. Offline. In the prototype: `tool:metro`.
- [x] **transit-4 Wake me before my stop.** A knock and a sound before you must get off, also with the screen off. *How:* Distance and timetable together. In tunnels it counts the time. Offline. In the prototype: `tool:wake`.
- [x] **transit-5 First and last.** The first and last train of the day, and a warning when the last one is near. *How:* Timetable of the day. Offline. In the prototype: `tool:depart`.
- [x] **transit-6 Which exit.** Gate number, lift, and which side of the road it comes out. *How:* Entrances with their numbers. Offline. In the prototype: `route:Khan Market:metro`.
- [x] **transit-7 Fewer changes, less walking.** Choose what matters: time, changes, walking, price or air condition. *How:* Several best answers at once, not only the fastest. Offline, and better online.
- [x] **transit-8 Fares.** The price of the ticket, where the fare is public. *How:* GTFS fares and a file of fare rules by city. Offline, and better online. In the prototype: `route:Jama Masjid:metro`.
- [x] **transit-9 Trains far away.** Long distance trains and night buses with changes across borders. *How:* Transitous. Online.
- [x] **transit-10 Ticket in one place.** Keep the picture or code of a ticket on the trip. It comes up when you are at the gate. *How:* Stored in the trip and shown by place. Offline.
- [x] **transit-11 Bike and metro.** Cycle to the station, ride, and walk the rest. *How:* Combined search with a bike leg first or last. Offline, and better online.

## vehicle: Fuel and charging

- [x] **vehicle-1 Chargers.** Plugs, speed, price and who runs it. *How:* OpenStreetMap, and Open Charge Map with a key that a person adds. Offline, and better online. In the prototype: `ask:charging`.
- [x] **vehicle-2 Trip with charging.** Knows your car, the climb, the cold and the load, and plans short stops. *How:* Use per kilometre from weight, speed, climb and temperature, then the best stops. Offline. In the prototype: `sheet:vehicle`.
- [x] **vehicle-3 Fuel prices.** Cheapest near your route in countries that publish prices. *How:* Official open feeds by country, listed in a file. Online.
- [x] **vehicle-4 Your garage.** Several vehicles, with size, use, plug and the date of the next service. *How:* Local data. Offline. In the prototype: `sheet:vehicle`.
- [x] **vehicle-5 Fuel book.** Tap once when you fill up. It knows the use and the cost over time. *How:* Local data with a small chart. Offline.
- [x] **vehicle-6 Range on the map.** A soft edge shows how far today's charge or tank goes, there and back. *How:* Reach over the road graph with energy as the cost. Offline. In the prototype: `tool:reach`.

## offline: Offline maps

- [x] **offline-1 Any shape, any size.** A country, a state, a city, a circle, or draw the edge with your finger. *How:* The shape becomes a list of map tiles. The app asks for exactly those pieces of one large file. Online. In the prototype: `draw`.
- [x] **offline-2 See the size first.** The size changes while you draw, and while you choose what to include. *How:* The directory of the file says how large each piece is, so it is no guess. Online. In the prototype: `draw`.
- [x] **offline-3 Choose what goes in.** Map, routes, search, heights, satellite, stories, photos and timetables, each with its size. *How:* Every part is a separate pack with its own size and version. Online. In the prototype: `draw`.
- [x] **offline-4 Along a trip.** Saves a band around your route, with more detail near the stops. *How:* A band around the line, wider at each stop. Online. In the prototype: `corridor`.
- [x] **offline-5 Updates itself.** New maps come at night on Wi-Fi, and only the pieces that changed. *How:* Each piece has a checksum; equal ones are not loaded again. Online. In the prototype: `go:offline`.
- [x] **offline-6 Saves by itself.** Before a trip it asks once, then keeps where you live and where you are going. *How:* Rules over trips, home and free space. Online. In the prototype: `go:offline`.
- [x] **offline-7 Pause, resume, limit.** Survives a closed app, a lost network and a full disk. *How:* Pieces are checked one by one and put in place whole. Online. In the prototype: `go:offline`.
- [x] **offline-8 Share a map nearby.** Give a saved region to a friend with no internet at all. *How:* Direct between two devices over Wi-Fi. Offline. In the prototype: `go:offline`.
- [x] **offline-9 On a memory card.** Keep regions on a card or an external disk. *How:* The folder of each region can be moved. Offline.
- [x] **offline-10 Only offline.** One switch, and yfgo makes no connection at all. *How:* The network layer refuses everything. Every page still works or says what it lacks. Offline. In the prototype: `sheet:net`.
- [x] **offline-11 How old is it.** Each region says the date of its data. *How:* The date is inside the file. Offline. In the prototype: `go:offline`.

## saved: Saved places

- [x] **saved-1 Lists with a face.** Want to go, loved it, for rainy days: with colour, icon and order. *How:* Local library. Offline. In the prototype: `go:saved`.
- [x] **saved-2 Bring them from Google.** All starred places, lists and reviews from Google Takeout, and from Organic Maps, OsmAnd, Maps.me and any GPX, KML, GeoJSON or CSV file. From Apple Maps place by place, because it gives no file. *How:* Readers for each file. What cannot be matched is shown, not dropped. Offline. In the prototype: `sheet:import`.
- [x] **saved-3 Been there.** Tick a place and rate it for yourself. *How:* Local library. Offline. In the prototype: `go:saved`.
- [x] **saved-4 Reminders by place.** "When I pass any pharmacy, remind me of plasters." *How:* Fences around the nearest matching places, moved as you move. Offline. In the prototype: `tool:remind`.
- [x] **saved-5 Shared lists.** Fill a list with friends. No accounts. *How:* Direct link between devices, changes merge by themselves. Online.
- [x] **saved-6 Home, work and more.** As many as you like, each with a time it is used. *How:* Local library. Offline. In the prototype: `go:saved`.
- [x] **saved-7 Colour the map.** Draw lines, areas and notes on the map and keep them as your own layer. *How:* Own shapes in the library, exported as GeoJSON or KML. Offline. In the prototype: `tool:sketch`.
- [x] **saved-8 Tags and smart lists.** "All cafes I rated 4 or more within 2 km" fills itself. *How:* A saved question to the index. Offline. In the prototype: `go:saved`.
- [x] **saved-9 Never lose one.** Everything can be undone for 30 days. *How:* Removed things wait in a bin. Offline.

## trips: Trips

- [x] **trips-1 Plan by day.** Drag places into days. It shows the walk, the time and what is closed that day. *How:* Order by the route engine, hours by date. Offline. In the prototype: `go:trips`.
- [x] **trips-2 Fill my day.** Give it a start, an end and what you like, and it proposes a day that is really possible. *How:* Rules over kind, hours, distance, rest and light. Offline. In the prototype: `go:trips`.
- [x] **trips-3 Everything in the trip.** Tickets, bookings, notes, money and people, all offline. *How:* Files kept inside the trip. Offline. In the prototype: `go:trips`.
- [x] **trips-4 Reads your bookings.** Drop a PDF, and flight, hotel and time are in the plan. *How:* Text of the file read on the device by rules for common formats. Offline.
- [x] **trips-5 Split the money.** Who paid what, in any currency. *How:* Local sums, rates of the day when online. Offline, and better online.
- [x] **trips-6 Packing list.** Made from the weather, the days and what you plan to do. *How:* Rules and the forecast. Offline, and better online.
- [x] **trips-7 Trip as a film.** A short film that flies along your trip with your photos. *How:* The map of the app flies along the days. A recording of the screen makes a video of it. Offline. In the prototype: `tool:film`.
- [x] **trips-8 Trip as a book.** A PDF with maps, days and photos, ready to print. *How:* Pages made on the device. Offline.
- [x] **trips-9 Good to know.** Plug, water, tipping, emergency numbers, holidays and money of the country. *How:* Wikidata and Wikivoyage, packed with a region. Offline. In the prototype: `sheet:country`.
- [x] **trips-10 Travel together.** Everyone sees and changes the same plan. *How:* Direct link between devices. Online.

## diary: Your diary

- [x] **diary-1 Where I was.** Every day as a line on the map, with places and times. Only on your devices. *How:* Low power location: visits and moves, not a constant GPS. Encrypted at rest. Offline. In the prototype: `go:diary`.
- [x] **diary-2 Fog of the city.** The map starts under fog, and your walks clear it. *How:* Pieces of about 40 m that you passed, painted as a mask. Offline. In the prototype: `tool:fog`.
- [x] **diary-3 How much of the city?.** Percent of the streets you know, by area. *How:* Walked length divided by all length in the graph. Offline. In the prototype: `tool:fog`.
- [x] **diary-4 Your year.** Kilometres, countries, highest point, longest walk, favourite corner. *How:* Sums over the diary. Offline. In the prototype: `go:diary`.
- [x] **diary-5 Photos on the map.** Your photos where they were taken. *How:* Position in the photo, read on the device. Offline.
- [x] **diary-6 Find that evening.** "Where did I eat in Jaipur in March?" *How:* The search index covers the diary too. Offline.
- [x] **diary-7 Bring your Google Timeline.** Reads the Timeline file and keeps it here. *How:* Reader for the exported file. Offline. In the prototype: `sheet:import`.
- [x] **diary-8 Forget.** Delete an hour, a place, a day or everything, truly. *How:* Removed from the file and the backups of the file. Offline. In the prototype: `go:diary`.
- [x] **diary-9 Badges that mean something.** First sunrise on a hill, all bridges of a river, 100 new streets. *How:* Rules over the diary; no points, no contest. Offline.

## together: Together

- [x] **together-1 Share where I am.** For 15 minutes, until I arrive, or until I stop it. A link works in any browser. *How:* Encrypted between devices. The link holds the key; a free relay only passes bytes it cannot read. Online. In the prototype: `tool:live`.
- [x] **together-2 I am home.** Tells one person when you arrive, or when you do not. *How:* A fence and a clock on your phone. Online. In the prototype: `tool:live`.
- [x] **together-3 Meet in the middle.** The fairest place for everyone, by real travel time and not by distance. *How:* Reach from each person added up; the best corner, then what is open there. Offline. In the prototype: `tool:middle`.
- [x] **together-4 Meet me here.** Drop a pin with a time, and see who is late. *How:* A shared place with live times. Online.
- [x] **together-5 Find each other.** At a concert: an arrow and a distance to your friend. *How:* Bluetooth and location between two phones. Offline. In the prototype: `tool:arrow`.
- [x] **together-6 Draw together.** Point and draw on the same map while you talk. *How:* Live link between devices. Online.
- [x] **together-7 Send without internet.** A place or route as a code on the screen, or by touch. *How:* QR and near field. Offline. In the prototype: `sheet:share`.

## outdoor: Outdoors

- [x] **outdoor-1 Trails.** Marked hiking, cycling and riding trails, with their signs. *How:* OpenStreetMap relations, drawn by our own style. Offline. In the prototype: `ask:trail`.
- [x] **outdoor-2 Record and follow.** Record a walk, or follow one, with a knock when you leave the path. *How:* Distance to the line, checked while you move. Offline. In the prototype: `tool:record`.
- [x] **outdoor-3 The way back.** One tap leads you back the way you came, even with no path on the map. *How:* Your own track, turned around. Offline. In the prototype: `tool:record`.
- [x] **outdoor-4 Panorama of peaks.** Hold up the phone and every summit gets its name. *How:* Height tiles and named peaks make the skyline on the device. Offline. In the prototype: `tool:point`.
- [x] **outdoor-5 Contours and slopes.** Height lines, steepness colours and avalanche angles. *How:* Made on the device from height tiles. Offline.
- [x] **outdoor-6 Water, huts and camps.** Springs, shelters, camp sites, toilets, fire places. *How:* Kinds in the index. Offline. In the prototype: `ask:water`.
- [x] **outdoor-7 Sea and lakes.** Sea marks, harbours, depth lines, tides and waves. *How:* OpenSeaMap, and marine forecast from Open-Meteo. Online.
- [x] **outdoor-8 Snow.** Slopes, lifts and cross country tracks, by difficulty. *How:* OpenStreetMap winter tags. Offline.
- [x] **outdoor-9 Barometer height.** Height from air pressure, steadier than GPS. *How:* The sensor of the phone, set right by the height of the map. Offline.
- [x] **outdoor-10 SOS card.** Your place in every form a rescuer may ask for, in large letters, with a light and a whistle. *How:* No internet and no menu needed. Offline. In the prototype: `tool:sos`.
- [x] **outdoor-11 Battery for days.** A walking mode that lasts for days on one charge. *How:* Fewer fixes, dark screen, no radio. Offline. In the prototype: `sheet:net`.

## sky: Sky and air

- [x] **sky-1 Rain radar.** Rain of the last two hours, moving over the map. *How:* RainViewer pictures. Online. In the prototype: `tool:rain`.
- [x] **sky-2 Weather anywhere.** Tap any point: now, today and ten days. *How:* MET Norway and Open-Meteo. Online. In the prototype: `here`.
- [x] **sky-3 Air quality.** Fine dust by hour, and routes with cleaner air. *How:* Open-Meteo air quality, and distance from large roads. Online. In the prototype: `sheet:layers`.
- [x] **sky-4 Sun and moon.** Rise, set, golden hour and the exact line where the sun goes down. *How:* Worked out on the device. Offline. In the prototype: `tool:sun`.
- [x] **sky-5 Sunset spots.** Where to stand tonight for the best view, and when to leave. *How:* Direction of the sun against buildings and hills, then viewpoints and roofs. Offline. In the prototype: `tool:sunset`.
- [x] **sky-6 Stars.** How dark the sky is there, and what is up tonight. *How:* Light map in the region pack and a small star list. Offline.
- [x] **sky-7 Northern lights.** The chance tonight, on the map. *How:* NOAA's open model. Online.
- [x] **sky-8 Earthquakes, storms, floods, fires.** Live warnings, and a word when one is near you or your trip. *How:* USGS, GDACS and the open warnings of each country. Online. In the prototype: `tool:alerts`.
- [x] **sky-9 Planes above you.** Tap a plane and see where it comes from. *How:* Open feed of ADSB.lol. Online. In the prototype: `tool:planes`.
- [x] **sky-10 Heat.** Cool places, water and shade when it is over 38 degrees. *How:* Kinds in the index, shade and forecast. Offline, and better online. In the prototype: `go:near`.

## tools: Tools

- [x] **tools-1 Measure.** Distance, area, height, direction and angle, by tapping. *How:* On the globe, not on flat paper. Offline. In the prototype: `tool:measure`.
- [x] **tools-2 How far can I get?.** Colours every street you can reach in 5, 10 or 20 minutes. *How:* One search over the graph; each street gets the minute it is reached. Offline. In the prototype: `tool:reach`.
- [x] **tools-3 15 minute check.** What an address has within a walk: food, school, doctor, park, metro. With a score that explains itself. *How:* Reach plus kinds. Offline. In the prototype: `tool:score`.
- [x] **tools-4 Find a flat.** Shows only the areas within your time to work, near a park and away from loud roads. *How:* Several reaches cut with each other. Offline. In the prototype: `tool:flat`.
- [x] **tools-5 True size.** Lift a country and drag it over another to see how big it really is. *How:* Moved on the globe and drawn again. Offline.
- [x] **tools-6 Dig a tunnel.** What is on the other side of the world? *How:* The opposite point. Offline. In the prototype: `tool:other`.
- [x] **tools-7 Ruler of time.** How far is it in walking days, in songs, in football fields. *How:* Plain sums. Offline. In the prototype: `sheet:units`.
- [x] **tools-8 Coordinates and codes.** Read, change and copy any form. *How:* On the device. Offline. In the prototype: `here`.
- [x] **tools-9 Compass, level, light.** A real compass, a spirit level, and a torch. *How:* Sensors of the phone. Offline. In the prototype: `tool:arrow`.
- [x] **tools-10 Time zones.** The clock at any place, and a good hour to call. *How:* Time zone shapes in the app. Offline. In the prototype: `here`.
- [x] **tools-11 Count and compare.** "How many pharmacies per 10,000 people here and there?" *How:* Counts over the index. Offline.
- [x] **tools-12 Read the road signs.** Point the camera at a sign and read it in your language. *How:* Text recognition and translation on the phone, each language loaded once. A computer reads the words, without the translation. Offline.
- [x] **tools-13 Money and units.** Turns prices, miles, feet and degrees into yours. *How:* Rates of the day, kept for offline. Offline, and better online. In the prototype: `sheet:units`.

## make: Make something

- [x] **make-1 Poster of any place.** Choose a place, a look and a size, and print it as large as a wall. *How:* The map is drawn in pieces at 300 dpi, as PNG, SVG or PDF. Offline. In the prototype: `tool:poster`.
- [x] **make-2 Draw with your run.** Choose a heart, a star, a letter or your own line, and get a real route in that shape. *How:* The shape is laid on the streets, turned and scaled until it fits best. Offline. In the prototype: `tool:heart`.
- [x] **make-3 Your own look.** Pick three colours, or a photo, and the map is made from them. *How:* The style builder gets a new list of colours; it keeps text readable. Offline. In the prototype: `sheet:looks`.
- [x] **make-4 Map for a wedding or a party.** A small drawn map with your places and words. *How:* Paper look with labels you place. Offline.
- [x] **make-5 City as a model.** Save a piece of the city as a 3D file to print. *How:* Buildings and heights as STL and 3MF. Offline.
- [x] **make-6 Live wallpaper.** Your city as a quiet background that follows the light of the day. *How:* Drawn once an hour. Offline.
- [x] **make-7 Put it on a website.** A map with your places as one file, no key and no counter. *How:* One page with the map piece inside. Offline.

## local: Made for here

- [x] **local-1 Show the driver.** The address in large local letters, to hold up in a taxi or auto. *How:* Local names and address order of the country. Offline. In the prototype: `tool:driver`.
- [x] **local-2 Is he taking the long way?.** Quietly compares the ride with the best way, and tells only you. *How:* Ride against route while moving. Offline. In the prototype: `tool:fare`.
- [x] **local-3 Landmark directions.** "Left after the temple, before the petrol pump", the way people really say it. *How:* Named, visible places near each turn. Offline. In the prototype: `drive`.
- [x] **local-4 DIGIPIN.** India's own address code, for every 4 metre square. *How:* India Post's open grid. Offline. In the prototype: `here`.
- [x] **local-5 Festival and rally days.** Streets that close on known days. *How:* Conditional tags and an open list by city. Offline, and better online.
- [x] **local-6 Prayer times and direction.** Mosque, temple, gurdwara and church hours, and the direction to pray. *How:* Sun position and the great circle. Offline.
- [x] **local-7 Street food by the hour.** Markets and stalls by the time they come alive. *How:* Hours and market days in OpenStreetMap. Offline. In the prototype: `go:around`.
- [x] **local-8 Water you can drink.** Free water, clean toilets and a cool place to sit. *How:* Kinds and tags in the index. Offline. In the prototype: `go:near`.

## fix: Fix the map

- [x] **fix-1 Add a missing place.** Three taps: what, where, name. The whole world gets it. *How:* Sent to OpenStreetMap with the person's own free login. Checked before sending. Online. In the prototype: `sheet:addplace`.
- [x] **fix-2 Is it still here?.** One quiet question when you stand in front of something old in the data. *How:* Oldest checked places near you, at most one a day. Online.
- [x] **fix-3 Fix hours by photo.** Take a photo of the sign and check what it read. *How:* Text recognition on the device. Offline, and better online.
- [x] **fix-4 Correct a road.** One way, closed, wrong name, new speed limit. *How:* Small forms that change exactly one tag. Online. In the prototype: `sheet:addplace`.
- [x] **fix-5 Leave a note.** Say in words what is wrong, and somebody nearby fixes it. *How:* OpenStreetMap notes, no login needed. Online. In the prototype: `sheet:addplace`.
- [x] **fix-6 Seen it live.** Your change appears on your own map at once. *How:* Kept as a small layer until the next map has it. Offline, and better online.

## safe: Safety and access

- [x] **safe-1 Walk with me.** Someone you trust follows your way home. If you stop for long, it asks you, then tells them. *How:* Live sharing with a clock on your phone. Online. In the prototype: `tool:live`.
- [x] **safe-2 Emergency numbers.** The right numbers of the country, offline. *How:* A checked list in the app. Offline. In the prototype: `tool:sos`.
- [x] **safe-3 Fake call.** Your phone rings when you want to leave. *How:* A call screen of our own. Offline.
- [x] **safe-4 For screen readers.** The whole app can be used without seeing the map. *How:* Lists, places and turns with labels and order; the map says what is around you. Offline.
- [x] **safe-5 Hear what is around.** Turn around and it names what is in front of you. *How:* Compass and index with sound from the side. Offline. In the prototype: `tool:guide`.
- [x] **safe-6 Step free.** Lifts, ramps, wide doors and accessible toilets on the map and in routes. *How:* wheelchair tags, and it says when it does not know. Offline. In the prototype: `sheet:filters`.
- [x] **safe-7 Colours for every eye.** Looks that work with every kind of colour blindness. *How:* Checked pairs, and never colour alone. Offline. In the prototype: `sheet:looks`.
- [x] **safe-8 Large buttons, one hand.** Everything important is in reach of a thumb. *How:* The sheet and the main buttons are at the bottom. Offline.

## pc: On the computer

- [x] **pc-1 A real desk map.** The plan beside the map, never over it, and keys for everything. *How:* Own layout from 860 px, not a stretched phone. Offline. In the prototype: `as:pc`.
- [x] **pc-2 Command field.** Ctrl K: a place, a page or a tool. *How:* The same search. Offline. In the prototype: `go:search`.
- [x] **pc-3 Drop anything on it.** Files, links, photos, a list of addresses from a table. *How:* Readers by kind. Offline, and better online. In the prototype: `sheet:files`.
- [x] **pc-4 Many tabs.** Several maps at once, each with its own look. *How:* Each tab is a view with a camera and layers. Offline.
- [x] **pc-5 A hundred addresses.** Paste a column of addresses and see all of them on the map. *How:* Search for each, with a list of the unsure ones. Offline.
- [x] **pc-6 Print.** Any map, on any paper, with scale and north. *How:* PDF made on the device. Offline. In the prototype: `tool:poster`.
- [x] **pc-7 Send to phone.** One click, and the phone shows it. *How:* Your devices talk to each other. Offline.

## system: Everywhere on your device

- [x] **system-1 Widgets.** The way home now, your car, the next place of a trip, a list, a small map and the day so far. *How:* On Android, drawn by the app when you leave it, with no internet of their own. The iPhone wants a second program for this, which an app that is not from the store cannot bring. Offline. In the prototype: `sheet:widgets`.
- [x] **system-2 Lock screen.** Next turn and arrival on the lock screen. *How:* The lasting notice of guidance on Android, a quiet notice for each turn on the iPhone. A Live Activity wants a second program, which an app that is not from the store cannot bring. Offline. In the prototype: `sheet:widgets`.
- [x] **system-3 Watch.** Turns on the wrist with a knock for left and right. *How:* Each turn is a notice of its own, and watches show the notices of the phone. Offline. In the prototype: `sheet:widgets`.
- [x] **system-4 Shortcuts and voice.** "Take me home", "where did I park". *How:* App Intents on iPhone, shortcuts on Android. Offline.
- [x] **system-5 Share to yfgo.** Any address or link from any app. *How:* Share target on phones, a system wide hotkey on computers. Offline.
- [x] **system-6 As your main map.** Opens geo: links and addresses from other apps. *How:* Registered for geo: and map links where the system allows it. Offline.
- [x] **system-7 Your devices, one map.** Lists, trips and diary on all your devices, with no account. *How:* Pairing by code. Changes go directly, encrypted. Offline, and better online. In the prototype: `sheet:devices`.
- [x] **system-8 One file backup.** Everything in one file that you own. *How:* Encrypted if you set a word, written in open formats inside. Offline. In the prototype: `sheet:devices`.

## private: Private and honest

- [x] **private-1 Who it talked to.** A live list of every server yfgo asked, how often, and what for. *How:* All connections pass one place in the code that counts them. Offline. In the prototype: `sheet:net`.
- [x] **private-2 No account.** Nothing to sign up for. Ever. *How:* There is no server of ours. Offline.
- [x] **private-3 Rounded place.** Weather and air get a place rounded to 10 km. *How:* Rounded before it leaves the device. Online. In the prototype: `sheet:net`.
- [x] **private-4 Where facts come from.** Tap any fact and see its source and its date. *How:* Source is stored with each fact. Offline. In the prototype: `place:India Gate`.
- [x] **private-5 Lock the diary.** Face or finger before the diary and home open. *How:* System lock. Offline. In the prototype: `go:diary`.
- [x] **private-6 Says what it does not know.** No made up traffic, no guessed hours, no invented ratings. *How:* Every unknown has its own words on screen. Offline.

## fun: Little surprises

- [x] **fun-1 Something new every few days.** One small card shows a feature you have not met yet, when it would help. *How:* Each feature has a moment, such as "first rain" or "near a metro". One card in three days, never twice. Offline. In the prototype: `surprise`.
- [x] **fun-2 Take me anywhere.** Shake, and it proposes one good place within your time. *How:* Weighted chance over places you have not seen. Offline. In the prototype: `surprise`.
- [x] **fun-3 Guess the city.** A satellite picture, five guesses, a new one every day, offline too. *How:* Pieces of the saved or low detail map. Offline.
- [x] **fun-4 Treasure hunt.** Hide clues in a park for children or friends. *How:* Places with a radius and a riddle, shared as a code. Offline. In the prototype: `tool:hunt`.
- [x] **fun-5 Letters from streets.** Write your name in real street shapes seen from above. *How:* Shapes found in the street graph. Offline. In the prototype: `tool:heart`.
- [x] **fun-6 Your corner of the world.** Where your friends' and your own paths cross most. *How:* Diary only, on the device. Offline.
- [x] **fun-7 Slow travel.** Flies along a river, a railway or a border while you drink tea. *How:* The camera follows a line. Offline. In the prototype: `tool:film`.
- [x] **fun-8 Longest straight walk.** The longest straight line you can walk from here. *How:* Search over the graph by angle. Offline.
- [x] **fun-9 Street name stories.** Who was this street named after? *How:* name:etymology in OpenStreetMap and Wikidata. Offline, and better online.
