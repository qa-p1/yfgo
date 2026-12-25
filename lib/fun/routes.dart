import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'anywhere_page.dart';
import 'discover.dart';
import 'guess_page.dart';
import 'hunt_page.dart';
import 'names_page.dart';
import 'slow_page.dart';
import 'straight_page.dart';

/// The pages, tools and settings of this folder.
final funPart = PartOfApp(
  routes: [
    yfRoute('/anywhere', (context, s) => const AnywherePage()),
    yfRoute('/guess', (context, s) => const GuessPage()),
    yfRoute('/hunt', (context, s) => const HuntPage()),
    yfRoute('/hunt/play', (context, s) => HuntPlayPage(link: s.given<String>() ?? '')),
    yfRoute('/slow', (context, s) => const SlowPage()),
    yfRoute('/straight', (context, s) => const StraightPage()),
    yfRoute('/names', (context, s) => const NamesPage()),
  ],
  entries: const [
    Entry(
      'Take me anywhere',
      Ph.shuffle,
      '/anywhere',
      words: 'surprise random bored shake somewhere new idea',
      order: 80,
      features: ['fun-2'],
    ),
    Entry(
      'Guess the city',
      Ph.buildings,
      '/guess',
      words: 'game quiz daily play streets',
      order: 81,
      features: ['fun-3'],
    ),
    Entry(
      'Treasure hunt',
      Ph.gift,
      '/hunt',
      words: 'game children kids birthday clue riddle geocaching',
      order: 82,
      features: ['fun-4'],
    ),
    Entry(
      'Slow travel',
      Ph.airplaneTilt,
      '/slow',
      words: 'fly border relax tea film watch calm',
      order: 83,
      features: ['fun-7'],
    ),
    Entry(
      'Longest straight walk',
      Ph.arrowUp,
      '/straight',
      words: 'line without turn record',
      order: 84,
      features: ['fun-8'],
    ),
    Entry(
      'Street name stories',
      Ph.signpost,
      '/names',
      words: 'named after who history road marg etymology',
      order: 85,
      features: ['fun-9'],
    ),
  ],
  start: startDiscover,
);
