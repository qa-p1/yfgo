import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'call_page.dart';
import 'sos_page.dart';
import 'walk_page.dart';

/// The pages, tools and settings of this folder.
final safePart = PartOfApp(
  routes: [
    yfRoute('/sos', (context, s) => const SosPage()),
    yfRoute('/safe/walk', (context, s) => const WalkPage()),
    yfRoute('/safe/call', (context, s) => const CallPage()),
    yfRoute('/safe/ring', (context, s) {
      final (name, wait) = s.given<(String, int)>() ?? ('', 0);
      return RingPage(name: name, wait: wait);
    }),
  ],
  // Watches for the answer also when its page is closed.
  start: (ref) => ref.listenManual(walkProvider, (_, _) {}),
  entries: const [
    Entry(
      'Help now',
      Ph.firstAidKit,
      '/sos',
      words: 'sos emergency police ambulance fire hospital rescue 112 100 whistle danger',
      order: 2,
      features: ['safe-2', 'outdoor-10'],
    ),
    Entry(
      'Walk with me',
      Ph.personSimpleWalk,
      '/safe/walk',
      words: 'safe home night follow trust alone check',
      order: 6,
      features: ['safe-1', 'together-2'],
    ),
    Entry(
      'Let my phone ring',
      Ph.phoneIncoming,
      '/safe/call',
      words: 'fake call escape leave ring',
      order: 50,
      features: ['safe-3'],
    ),
  ],
);
