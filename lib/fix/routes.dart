import 'dart:async';

import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/entries.dart';
import '../core/fixes.dart';
import '../core/page.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import 'add_page.dart';
import 'fix_page.dart';
import 'note_page.dart';
import 'notes.dart';
import 'yours_page.dart';

/// The pages, tools and settings of this folder.
final fixPart = PartOfApp(
  routes: [
    yfRoute('/fix', (context, s) => const YourFixesPage()),
    yfRoute('/fix/add', (context, s) => AddPage(spot: s.given<Spot>(), name: s.uri.queryParameters['name'] ?? '')),
    yfRoute(
      '/fix/place',
      (context, s) => switch (s.given<Spot>()) {
        final Spot x => FixPage(spot: x),
        // From a link or after the system closed the app there is no place to correct.
        _ => const YourFixesPage(),
      },
    ),
    yfRoute('/fix/note', (context, s) => NotePage(spot: s.given<Spot>())),
  ],
  entries: const [
    Entry(
      'Fix the map',
      Ph.pencilSimple,
      '/fix',
      words: 'wrong missing correct edit osm openstreetmap report mistake shop closed',
      order: 60,
      features: ['fix-1', 'fix-2', 'fix-3', 'fix-4', 'fix-5', 'fix-6'],
    ),
  ],
  // What waited for internet goes out when the app opens, if there is any.
  start: (ref) => ref.listenManual(fixesProvider, (old, l) {
    if ((old ?? const []).isNotEmpty || !l.any((f) => f.waits) || l.first.when > Clock.unix - 60) return;
    if (!ref.read(settingsProvider.notifier).get(onlyOffline)) unawaited(ref.read(notesProvider).sendWaiting());
  }),
);
