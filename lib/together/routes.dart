import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'find_page.dart';
import 'live_page.dart';
import 'meet_page.dart';
import 'middle_page.dart';
import 'share_page.dart';

/// The pages, tools and settings of this folder.
final togetherPart = PartOfApp(
  routes: [
    yfRoute('/share', (context, s) => const SharePage()),
    yfRoute('/live', (context, s) => LivePage(secret: s.given<String>() ?? '')),
    yfRoute('/live/find', (context, s) {
      final (secret, author) = s.given<(String, String)>() ?? ('', '');
      return FindPage(secret: secret, author: author);
    }),
    yfRoute('/meet', (context, s) => MeetPage(spot: s.given<Spot>())),
    yfRoute('/middle', (context, s) => const MiddlePage()),
  ],
  entries: const [
    Entry(
      'Share where I am',
      Ph.shareNetwork,
      '/share',
      words: 'live location friends family follow eta arrival trip convoy draw together',
      order: 5,
      features: ['together-1', 'together-6', 'drive-12'],
    ),
    Entry(
      'Meet somewhere',
      Ph.usersThree,
      '/meet',
      words: 'meeting friends late time appointment',
      order: 48,
      features: ['together-4', 'together-5'],
    ),
    Entry(
      'Meet in the middle',
      Ph.arrowsInLineHorizontal,
      '/middle',
      words: 'fair halfway between friends',
      order: 49,
      features: ['together-3'],
    ),
  ],
);
