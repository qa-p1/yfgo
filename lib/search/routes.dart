import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import '../core/yours.dart';
import '../map/ui/gone_page.dart';
import 'along_page.dart';
import 'around_page.dart';
import 'draw_page.dart';
import 'link_page.dart';
import 'near_page.dart';
import 'nearest_page.dart';
import 'pick_map_page.dart';
import 'picture_page.dart';
import 'search.dart';
import 'search_page.dart';

/// The pages, tools and settings of this folder.
final searchPart = PartOfApp(
  // What is yours is known to every page from the start: a provider that nobody listens to sleeps.
  start: (ref) => ref.listenManual(yoursForSearch, (_, _) {}),
  routes: [
    yfRoute('/around', (context, s) => const AroundPage()),
    yfRoute(
      '/search',
      (context, s) => SearchPage(words: s.uri.queryParameters['q'] ?? '', listen: s.uri.queryParameters['mic'] == '1'),
    ),
    yfRoute('/search/picture', (context, s) => PicturePage(path: s.extra is String ? s.extra! as String : null)),
    yfRoute('/search/link', (context, s) => LinkPage(text: s.uri.queryParameters['text'] ?? '')),
    yfRoute('/search/draw', (context, s) => const DrawSearchPage()),
    yfRoute('/pick', (context, s) => SearchPage(pick: s.uri.queryParameters['title'] ?? '')),
    yfRoute('/pick/map', (context, s) => PickMapPage(title: s.uri.queryParameters['title'] ?? '')),
    yfRoute(
      '/near/:kind',
      (context, s) => NearPage(
        kind: s.pathParameters['kind']!,
        at: s.extra is Spot ? s.extra! as Spot : null,
        shape: s.extra is String ? s.extra! as String : null,
      ),
    ),
    yfRoute('/nearest', (context, s) => const NearestPage()),
    yfRoute(
      '/along',
      (context, s) => switch (s.given<AlongAsk>()) {
        final x? => AlongPage(ask: x),
        _ => const GonePage(),
      },
    ),
  ],
  entries: const [
    Entry(
      'Search',
      Ph.magnifyingGlass,
      '/search',
      words: 'find look place street address',
      kind: EntryKind.page,
      order: 1,
      features: [
        'find-1', 'find-2', 'find-3', 'find-4', 'find-8', 'find-12', 'find-14', 'find-15', //
        'smart-1',
        'smart-2',
        'smart-3',
        'smart-4',
        'smart-5',
        'smart-6',
        'smart-7',
        'smart-14',
        'smart-15',
        'smart-16', //
      ],
    ),
    Entry(
      'Around me',
      Ph.compass,
      '/around',
      words: 'near nearby open now what',
      kind: EntryKind.page,
      order: 2,
      features: ['find-5'],
    ),
    Entry(
      'Nearest help',
      Ph.firstAidKit,
      '/nearest',
      words: 'emergency hospital police doctor toilet water cash help',
      order: 3,
      features: ['find-7'],
    ),
    Entry(
      'Speak to search',
      Ph.microphone,
      '/search?mic=1',
      words: 'voice microphone talk say',
      order: 30,
      features: ['find-13'],
    ),
    Entry(
      'Search by picture',
      Ph.image,
      '/search/picture',
      words: 'photo screenshot flyer scan read text',
      order: 31,
      features: ['find-10'],
    ),
    Entry(
      'Paste a link',
      Ph.linkSimple,
      '/search/link',
      words: 'google maps apple whatsapp geo url code coordinates plus digipin',
      order: 32,
      features: ['find-11', 'find-12'],
    ),
    Entry(
      'Draw where to look',
      Ph.scribble,
      '/search/draw',
      words: 'lasso circle inside area finger',
      order: 33,
      features: ['find-9'],
    ),
  ],
);
