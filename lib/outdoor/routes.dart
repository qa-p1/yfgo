import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'huts_page.dart';
import 'peaks_page.dart';
import 'sea_page.dart';

/// The pages, tools and settings of this folder.
final outdoorPart = PartOfApp(
  routes: [
    yfRoute('/peaks', (context, s) => PeaksPage(spot: s.given<Spot>())),
    yfRoute('/huts', (context, s) => const HutsPage()),
    yfRoute('/sea', (context, s) => const SeaPage()),
  ],
  entries: const [
    Entry(
      'Every peak you see',
      Ph.mountains,
      '/peaks',
      words: 'mountain summit panorama skyline names hill himalaya',
      order: 37,
      features: ['outdoor-4'],
    ),
    Entry(
      'Water, huts and camps',
      Ph.tent,
      '/huts',
      words: 'spring shelter camping toilet viewpoint waterfall cave hiking trek',
      order: 38,
      features: ['outdoor-6'],
    ),
    Entry(
      'Sea: tides and waves',
      Ph.waves,
      '/sea',
      words: 'tide high low water beach swim surf harbour boat',
      order: 39,
      features: ['outdoor-7'],
    ),
  ],
);
