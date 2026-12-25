import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'clock_page.dart';
import 'compass_page.dart';
import 'convert_page.dart';
import 'count_page.dart';
import 'flat_page.dart';
import 'measure_page.dart';
import 'other_page.dart';
import 'point_page.dart';
import 'reach_page.dart';
import 'score_page.dart';
import 'sign_page.dart';
import 'size_page.dart';
import 'sun_page.dart';

/// The pages, tools and settings of this folder.
final toolsPart = PartOfApp(
  routes: [
    yfRoute('/sign', (context, s) => SignPage(words: s.given<String>() ?? '')),
    yfRoute('/sun', (context, s) => const SunPage()),
    yfRoute('/point', (context, s) => const PointPage()),
    yfRoute('/measure', (context, s) => MeasurePage(from: s.given<Spot>()?.at)),
    yfRoute('/reach', (context, s) => ReachPage(spot: s.given<Spot>())),
    yfRoute('/score', (context, s) => ScorePage(spot: s.given<Spot>())),
    yfRoute('/flat', (context, s) => FlatPage(spot: s.given<Spot>())),
    yfRoute('/compass', (context, s) => const CompassPage()),
    yfRoute('/clock', (context, s) => ClockPage(spot: s.given<Spot>())),
    yfRoute('/size', (context, s) => const SizePage()),
    yfRoute('/other', (context, s) => OtherSidePage(spot: s.given<Spot>())),
    yfRoute('/convert', (context, s) => const ConvertPage()),
    yfRoute('/count', (context, s) => CountPage(spot: s.given<Spot>())),
  ],
  entries: const [
    Entry(
      'Read a sign',
      Ph.translate,
      '/sign',
      words: 'translate sign menu camera language text photo read',
      order: 42,
      features: ['tools-12'],
    ),
    Entry(
      'Measure',
      Ph.ruler,
      '/measure',
      words: 'distance area ruler angle direction length size plot land',
      order: 20,
      features: ['tools-1'],
    ),
    Entry(
      'How far can I get?',
      Ph.timer,
      '/reach',
      words: 'reach isochrone minutes range walk time',
      order: 21,
      features: ['tools-2'],
    ),
    Entry(
      'Compass and level',
      Ph.compass,
      '/compass',
      words: 'north torch flashlight light spirit level barometer altitude height bubble',
      order: 22,
      features: ['tools-9', 'outdoor-9'],
    ),
    Entry(
      'Sun and shade',
      Ph.sun,
      '/sun',
      words: 'shadow sunrise sunset golden hour moon light photo time day',
      order: 30,
      features: ['map-3', 'sky-4'],
    ),
    Entry(
      'What is that over there?',
      Ph.binoculars,
      '/point',
      words: 'point compass name hill mountain tower building look',
      order: 31,
      features: ['find-16'],
    ),
    Entry(
      '15 minute check',
      Ph.house,
      '/score',
      words: 'walk score address neighbourhood rent move',
      order: 32,
      features: ['tools-3'],
    ),
    Entry(
      'Where could I live?',
      Ph.buildings,
      '/flat',
      words: 'flat apartment rent house home commute work area',
      order: 33,
      features: ['tools-4'],
    ),
    Entry(
      'Money and units',
      Ph.calculator,
      '/convert',
      words: 'currency exchange rate convert miles feet fahrenheit rupee dollar',
      order: 34,
      features: ['tools-13'],
    ),
    Entry('World clock', Ph.clock, '/clock', words: 'time zone call hour', order: 35, features: ['tools-10']),
    Entry(
      'Count and compare',
      Ph.chartBar,
      '/count',
      words: 'how many statistics compare number',
      order: 36,
      features: ['tools-11'],
    ),
    Entry(
      'True size',
      Ph.globeHemisphereEast,
      '/size',
      words: 'country compare greenland mercator big',
      order: 60,
      features: ['tools-5'],
    ),
    Entry(
      'Dig a tunnel',
      Ph.shovel,
      '/other',
      words: 'antipode other side of the world',
      order: 61,
      features: ['tools-6'],
    ),
  ],
);
