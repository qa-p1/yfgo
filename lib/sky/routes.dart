import 'cameras_page.dart';
import 'keyed.dart';

import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'cool_page.dart';
import 'planes_page.dart';
import 'radar_page.dart';
import 'sunset_page.dart';
import 'tonight_page.dart';
import 'warnings_page.dart';
import 'weather_page.dart';

/// The pages, tools and settings of this folder.
final skyPart = PartOfApp(
  start: watchKeyedLayers,
  routes: [
    yfRoute('/weather', (context, s) => WeatherPage(spot: s.given<Spot>())),
    yfRoute('/cameras', (context, s) => const CamerasPage()),
    yfRoute('/radar', (context, s) => const RadarPage()),
    yfRoute('/warnings', (context, s) => const WarningsPage()),
    yfRoute('/planes', (context, s) => const PlanesPage()),
    yfRoute('/tonight', (context, s) => const TonightPage()),
    yfRoute('/sunset', (context, s) => const SunsetPage()),
    yfRoute('/cool', (context, s) => const CoolPage()),
  ],
  over: const [WeatherOnMap()],
  entries: const [
    Entry(
      'Cameras now',
      Ph.videoCamera,
      '/cameras',
      words: 'webcam camera live view look windy beach mountain snow',
      order: 43,
    ),
    Entry(
      'Rain radar',
      Ph.cloudRain,
      '/radar',
      words: 'rain clouds storm monsoon weather map moving snow',
      order: 11,
      features: ['sky-1'],
    ),
    Entry(
      'Weather',
      Ph.cloudSun,
      '/weather',
      words: 'rain temperature forecast ten days wind uv air quality',
      order: 10,
      features: ['sky-2', 'sky-3'],
    ),
    Entry(
      'Best sunset',
      Ph.sunHorizon,
      '/sunset',
      words: 'sunrise view golden hour photo viewpoint',
      order: 40,
      features: ['sky-5'],
    ),
    Entry(
      'The sky tonight',
      Ph.sparkle,
      '/tonight',
      words: 'stars planets moon northern lights aurora milky way dark',
      order: 41,
      features: ['sky-6', 'sky-7'],
    ),
    Entry(
      'Planes above you',
      Ph.airplane,
      '/planes',
      words: 'flight aircraft radar airplane',
      order: 42,
      features: ['sky-9'],
    ),
    Entry(
      'Earthquakes, storms, fires',
      Ph.warning,
      '/warnings',
      words: 'flood cyclone volcano disaster alert warning',
      order: 43,
      features: ['sky-8'],
    ),
    Entry(
      'Cool places',
      Ph.thermometerCold,
      '/cool',
      words: 'heat hot summer water shade air conditioning',
      order: 44,
      features: ['sky-10'],
    ),
  ],
);
