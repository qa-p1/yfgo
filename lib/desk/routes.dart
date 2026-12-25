import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import 'addresses_page.dart';
import 'desk.dart';
import 'keys_page.dart';

/// The pages, tools and settings of this folder.
final deskPart = PartOfApp(
  routes: [
    yfRoute('/addresses', (context, s) => AddressesPage(path: s.given<String>() ?? '')),
    yfRoute('/shortcuts', (context, s) => const KeysPage()),
  ],
  entries: [
    const Entry(
      'A list of addresses',
      Ph.listBullets,
      '/addresses',
      words: 'csv table excel column many geocode customers spreadsheet import',
      order: 68,
      features: ['pc-3', 'pc-5'],
    ),
    if (isDesk)
      const Entry(
        'Keys',
        Ph.keyboard,
        '/shortcuts',
        words: 'keyboard shortcuts hotkeys tabs',
        kind: EntryKind.page,
        order: 180,
        features: ['pc-1', 'pc-2', 'pc-4'],
      ),
  ],
);
