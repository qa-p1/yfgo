import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/bridge/api/route.dart';
import '../core/spot.dart';
import '../core/ui/pick_first.dart';
import '../core/words/words.dart';
import '../world/ways.dart';
import 'arrow_page.dart';
import 'free_page.dart';
import 'guide_page.dart';
import 'round_page.dart';
import 'units_page.dart';

/// The pages, tools and settings of this folder.
final walkPart = PartOfApp(
  routes: [
    yfRoute(
      '/walk/round',
      (context, state) => RoundPage(
        surprise: state.uri.queryParameters['new'] == '1',
        by: state.uri.queryParameters['by'] == 'bike' ? YfBy.bike : YfBy.walk,
        shade: state.uri.queryParameters['shade'] == '1',
      ),
    ),
    yfRoute('/arrow', (context, state) {
      final x = state.extra;
      return x is Spot
          ? ArrowPage(to: x)
          : PickFirst(
              title: w('Where should the arrow point?'),
              then: (s) => ArrowPage(to: s),
            );
    }),
    yfRoute('/walk/guide', (context, state) => WalkGuidePage(way: state.extra as Way?)),
    yfRoute('/walk/free', (context, state) => const FreePage()),
    yfRoute('/walk/units', (context, state) => const UnitsPage()),
  ],
  entries: const [
    Entry(
      'Round trip',
      Ph.arrowsClockwise,
      '/walk/round',
      words: 'loop circle walk run jog minutes back home quiet shade',
      features: ['walk-5'],
      order: 20,
    ),
    Entry(
      'Surprise me',
      Ph.sparkle,
      '/walk/round?new=1',
      words: 'new streets never been discover wander random',
      features: ['walk-6'],
      order: 21,
    ),
    Entry(
      'Walking guide',
      Ph.headphones,
      '/walk/guide',
      words: 'stories audio tour listen tell history ear blind name in front',
      features: ['walk-7', 'safe-5'],
      order: 22,
    ),
    Entry(
      'Just an arrow',
      Ph.navigationArrow,
      '/arrow',
      words: 'compass direction distance wander no route',
      features: ['walk-8'],
      order: 23,
    ),
    Entry(
      'Step free',
      Ph.wheelchairMotion,
      '/walk/free',
      words: 'wheelchair stairs lift ramp pram suitcase kerb accessible toilet steep',
      features: ['walk-4', 'safe-6'],
      order: 24,
    ),
    Entry(
      'Steps, not minutes',
      Ph.footprints,
      '/walk/units',
      words: 'units steps songs music length walk',
      kind: EntryKind.setting,
      features: ['walk-11'],
      order: 60,
    ),
  ],
);
