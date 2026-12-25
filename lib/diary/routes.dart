import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'day_page.dart';
import 'diary.dart';
import 'find_page.dart';
import 'fog_page.dart';
import 'lock.dart';
import 'more_page.dart';
import 'photos_page.dart';
import 'year_page.dart';

/// The pages, tools and settings of this folder.
final diaryPart = PartOfApp(
  routes: [
    yfRoute('/diary', (context, s) => Locked(child: DayPage(day: s.given<String>()))),
    yfRoute('/diary/find', (context, s) => const Locked(child: FindDayPage())),
    yfRoute('/diary/fog', (context, s) => const Locked(child: FogPage())),
    yfRoute('/diary/year', (context, s) => const Locked(child: YearPage())),
    yfRoute('/diary/photos', (context, s) => const Locked(child: PhotosPage())),
    yfRoute('/diary/more', (context, s) => const Locked(child: DiaryMorePage())),
  ],
  // It writes while the app lives, whatever page is open.
  start: (ref) => ref.listenManual(diaryProvider, (_, _) {}),
  entries: const [
    Entry(
      'Diary',
      Ph.notebook,
      '/diary',
      words: 'timeline history where i was days visits journal',
      order: 7,
      features: ['diary-1', 'diary-8'],
    ),
    Entry(
      'Fog of the city',
      Ph.cloudFog,
      '/diary/fog',
      words: 'explore streets percent unlock game',
      order: 51,
      features: ['diary-2', 'diary-3'],
    ),
    Entry(
      'Your year',
      Ph.trophy,
      '/diary/year',
      words: 'statistics kilometres countries badges summary',
      order: 52,
      features: ['diary-4', 'diary-9'],
    ),
    Entry(
      'Photos on the map',
      Ph.image,
      '/diary/photos',
      words: 'pictures gallery camera album',
      order: 53,
      features: ['diary-5'],
    ),
    Entry(
      'Bring your Google Timeline',
      Ph.downloadSimple,
      '/diary/more',
      words: 'import takeout location history lock forget delete',
      kind: EntryKind.setting,
      order: 54,
      features: ['diary-7', 'private-5'],
    ),
  ],
);
