import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import '../map/ui/gone_page.dart';
import 'choose_page.dart';
import 'homes_page.dart';
import 'list_page.dart';
import 'remind.dart';
import 'remind_page.dart';
import 'saved_page.dart';

/// The pages, tools and settings of this folder.
final savedPart = PartOfApp(
  start: (ref) => ref.listenManual(remindWatch, (_, _) {}),
  routes: [
    yfRoute('/saved', (context, s) => const SavedPage()),
    yfRoute('/saved/list', (context, s) => ListPage(id: s.given<String>())),
    yfRoute(
      '/saved/choose',
      (context, s) => switch (s.given<Spot>()) {
        final x? => ChoosePage(spot: x),
        _ => const GonePage(),
      },
    ),
    yfRoute('/saved/homes', (context, s) => const HomesPage()),
    yfRoute('/remind', (context, s) => const RemindPage()),
    yfRoute('/remind/new', (context, s) {
      final x = s.extra;
      return NewReminderPage(id: x is String ? x : null, spot: x is Spot ? x : null);
    }),
  ],
  entries: const [
    Entry(
      'Saved places',
      Ph.bookmarkSimple,
      '/saved',
      words: 'favourites starred lists want to go been bookmarks',
      kind: EntryKind.page,
      features: ['saved-1', 'saved-3', 'saved-8'],
      order: 3,
    ),
    Entry(
      'Home, work and more',
      Ph.house,
      '/saved/homes',
      words: 'home work school gym address places names time',
      features: ['saved-6'],
      order: 15,
    ),
    Entry(
      'Remind me at a place',
      Ph.bell,
      '/remind',
      words: 'reminder location pass shop pharmacy when i am near note',
      features: ['saved-4'],
      order: 16,
    ),
  ],
);
