import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import '../map/ui/gone_page.dart';
import 'cards.dart';
import 'here_page.dart';
import 'inside_page.dart';
import 'place_page.dart';
import 'scan_page.dart';
import 'share_page.dart';
import 'story_page.dart';
import 'street.dart';
import 'wiki.dart';

const _nowhere = Spot(at: (0, 0));

/// The pages, tools and settings of this folder.
final placePart = PartOfApp(
  routes: [
    yfRoute('/place', (context, s) => PlacePage(spot: s.given<Spot>() ?? _nowhere)),
    yfRoute('/here', (context, s) => const HerePage()),
    yfRoute('/place/share', (context, s) => SharePage(spot: s.given<Spot>() ?? _nowhere)),
    yfRoute(
      '/place/story',
      (context, s) => switch (s.given<Story>()) {
        final x? => StoryPage(story: x),
        _ => const GonePage(),
      },
    ),
    yfRoute('/place/street', (context, s) => StreetPage(spot: s.given<Spot>() ?? _nowhere)),
    yfRoute('/inside', (context, s) => InsidePage(spot: s.given<Spot>() ?? _nowhere)),
    yfRoute('/streets', (context, s) => const StreetHere()),
    yfRoute('/scan', (context, s) => ScanPage(give: s.uri.queryParameters['give'] == '1')),
    yfRoute('/place/photos', (context, s) {
      final x = s.extra;
      return x is (Spot, int) ? PhotosPage(spot: x.$1, first: x.$2) : const GonePage();
    }),
  ],
  entries: const [
    Entry(
      'Scan a code',
      Ph.qrCode,
      '/scan',
      words: 'qr camera friend place link poster read',
      order: 41,
      features: ['together-7'],
    ),
    Entry(
      'Street photos',
      Ph.camera,
      '/streets',
      words: 'street view panoramax mapillary walk look',
      order: 40,
      features: ['place-5'],
    ),
  ],
);
