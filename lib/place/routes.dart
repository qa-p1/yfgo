import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'cards.dart';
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
    yfRoute('/place', (context, s) => PlacePage(spot: s.extra as Spot? ?? _nowhere)),
    yfRoute('/place/share', (context, s) => SharePage(spot: s.extra as Spot? ?? _nowhere)),
    yfRoute('/place/story', (context, s) => StoryPage(story: s.extra! as Story)),
    yfRoute('/place/street', (context, s) => StreetPage(spot: s.extra as Spot? ?? _nowhere)),
    yfRoute('/streets', (context, s) => const StreetHere()),
    yfRoute('/scan', (context, s) => ScanPage(give: s.uri.queryParameters['give'] == '1')),
    yfRoute('/place/photos', (context, s) {
      final (spot, first) = s.extra! as (Spot, int);
      return PhotosPage(spot: spot, first: first);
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
