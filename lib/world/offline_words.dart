import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/words/amounts.dart';
import '../core/words/words.dart';
import 'download.dart';
import 'regions.dart';

/// The parts in the order in which they are shown.
const shownParts = [
  Part.map, Part.places, Part.routes, Part.times, Part.heights, Part.stories, Part.photos, Part.satellite, //
];

/// Title, one line, and the sign of a part.
(String, String, IconData) partSay(Part p) => switch (p) {
  Part.map => (w('Map'), w('Streets, houses and signs'), Ph.mapTrifold),
  Part.places => (w('Search'), w('Places, streets and house numbers'), Ph.magnifyingGlass),
  Part.routes => (w('Ways'), w('By car, on foot, by bike, with a voice'), Ph.path),
  Part.times => (w('Timetables'), w('Metro, bus and train, where they are published'), Ph.trainSimple),
  Part.heights => (w('Heights'), w('Climbs, contour lines and mountains'), Ph.mountains),
  Part.stories => (w('Stories'), w('What Wikipedia says about known places'), Ph.bookOpen),
  Part.photos => (w('Photos'), w('One picture of each known place'), Ph.image),
  // Never shown on its own.
  Part.limits => (w('Ways'), w('Lanes and low bridges'), Ph.path),
  Part.satellite => (w('Satellite'), w('Pictures from space, 10 m to a point'), Ph.planet),
};

String sizeSay(Amounts a, int bytes, {bool about = false}) =>
    about ? w('about {n}', {'n': a.bytes(bytes)}) : a.bytes(bytes);

/// What a download does now, in one line.
String loadingSay(Amounts a, Loading l) => switch (l.stage) {
  LoadStage.paused => w('Paused'),
  LoadStage.waits => w('Comes next'),
  LoadStage.line => l.why == null ? w('Waits for Wi-Fi') : w('Goes on when there is a connection'),
  LoadStage.failed => l.why?.say ?? w('That did not work.'),
  LoadStage.runs when l.part == null || l.all <= 0 => w('Getting ready'),
  LoadStage.runs => [
    partSay(l.part!).$1,
    w('{done} of {all}', {'done': a.bytes(l.done), 'all': a.bytes(l.all)}),
    if (l.left case final s? when s > 2) w('{time} left', {'time': a.time(s.toDouble())}),
  ].join(', '),
};
