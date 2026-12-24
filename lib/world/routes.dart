import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/settings.dart';
import 'auto.dart';
import 'download.dart';
import 'draw_page.dart';
import 'hand_page.dart';
import 'night.dart';
import 'notice.dart';
import 'offline_page.dart';
import 'online.dart';
import 'region_page.dart';
import 'save_page.dart';
import 'shelf.dart';
import 'trip_page.dart';
import 'update.dart';

/// The pages, tools and settings of this folder.
final worldPart = PartOfApp(
  start: (ref) {
    ref
      ..read(aheadProvider)
      ..read(shelfProvider)
      ..read(downloadsProvider)
      ..read(autoProvider)
      ..read(updatesProvider)
      ..read(noticeProvider);
    ref.listenManual(setting(updatesAlone), (_, on) => planNight(on).ignore(), fireImmediately: true);
  },
  routes: [
    yfRoute('/offline', (context, s) => const OfflinePage()),
    yfRoute('/offline/draw', (context, s) => const DrawAreaPage()),
    yfRoute('/offline/trip', (context, s) => TripPage(ask: s.extra is TripAsk ? s.extra! as TripAsk : null)),
    yfRoute(
      '/offline/save',
      (context, s) => s.extra is SaveAsk ? SavePage(ask: s.extra! as SaveAsk) : const SaveSeenPage(),
    ),
    yfRoute('/offline/region/:id', (context, s) => RegionPage(id: s.pathParameters['id']!)),
    yfRoute('/offline/folders', (context, s) => const FoldersPage()),
    yfRoute('/offline/give/:id', (context, s) => GivePage(id: s.pathParameters['id']!)),
    yfRoute('/offline/take', (context, s) => TakePage(link: s.extra is String ? s.extra! as String : null)),
  ],
  entries: const [
    Entry(
      'Offline maps',
      Ph.downloadSimple,
      '/offline',
      words: 'download save map region no internet country city',
      kind: EntryKind.page,
      order: 6,
      features: ['offline-5', 'offline-7', 'offline-10', 'offline-11', 'fast-6', 'smart-12'],
    ),
    Entry(
      'Save this area',
      Ph.frameCorners,
      '/offline/save',
      words: 'offline download here now',
      order: 40,
      features: ['offline-1', 'offline-2', 'offline-3'],
    ),
    Entry(
      'Draw an area to save',
      Ph.scribble,
      '/offline/draw',
      words: 'offline download circle finger shape',
      order: 41,
      features: ['offline-1', 'offline-2'],
    ),
    Entry(
      'Save along a trip',
      Ph.path,
      '/offline/trip',
      words: 'offline download route way corridor band',
      order: 42,
      features: ['offline-4'],
    ),
    Entry(
      'Get a map from a friend',
      Ph.devices,
      '/offline/take',
      words: 'offline share nearby wifi file',
      order: 43,
      features: ['offline-8'],
    ),
    Entry(
      'Where maps are kept',
      Ph.hardDrive,
      '/offline/folders',
      words: 'memory card disk folder storage move',
      kind: EntryKind.setting,
      order: 60,
      features: ['offline-9'],
    ),
  ],
);
