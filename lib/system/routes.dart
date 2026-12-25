import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/net/asked.dart';
import '../core/page.dart';
import 'about_page.dart';
import 'backup_page.dart';
import 'features_page.dart';
import 'language_page.dart';
import 'look_page.dart';
import 'net_page.dart';
import 'tools_page.dart';
import 'units_page.dart';
import 'you_page.dart';

/// The pages, tools and settings of this folder.
final systemPart = PartOfApp(
  start: (ref) => ref.listenManual(askedWatch, (_, _) {}),
  routes: [
    yfRoute('/you', (context, s) => const YouPage()),
    yfRoute('/tools', (context, s) => const ToolsPage()),
    yfRoute('/features', (context, s) => const FeaturesPage()),
    yfRoute('/net', (context, s) => const NetPage()),
    yfRoute('/look', (context, s) => const LookPage()),
    yfRoute('/units', (context, s) => const UnitsOfPage()),
    yfRoute('/language', (context, s) => const LanguagePage()),
    yfRoute('/backup', (context, s) => const BackupPage()),
    yfRoute('/about', (context, s) => const AboutPage()),
  ],
  entries: const [
    Entry('All tools', Ph.ruler, '/tools', words: 'tools everything menu', kind: EntryKind.page, order: 5),
    Entry(
      'Everything it does',
      Ph.sparkle,
      '/features',
      words: 'features list help what can new',
      kind: EntryKind.page,
      order: 6,
    ),
    Entry(
      'Who yfgo talked to',
      Ph.shieldCheck,
      '/net',
      words: 'privacy internet server offline network data private tracking connection only',
      kind: EntryKind.setting,
      features: ['private-1', 'private-2', 'private-3', 'private-6', 'offline-10'],
      order: 20,
    ),
    Entry(
      'Leave no trace',
      Ph.maskHappy,
      '/net',
      words: 'incognito private mode hidden secret history off',
      kind: EntryKind.setting,
      order: 21,
    ),
    Entry(
      'Colours and icon',
      Ph.palette,
      '/look',
      words: 'theme dark light black white coral leaf lime night colour color',
      kind: EntryKind.setting,
      order: 12,
    ),
    Entry(
      'Units',
      Ph.ruler,
      '/units',
      words: 'miles kilometres km feet yards hours clock 12 24 celsius fahrenheit temperature numbers',
      kind: EntryKind.setting,
      order: 61,
    ),
    Entry(
      'Language',
      Ph.translate,
      '/language',
      words: 'language hindi punjabi tamil english spanish french german words',
      kind: EntryKind.setting,
      order: 62,
    ),
    Entry(
      'Backup',
      Ph.fileLock,
      '/backup',
      words: 'save export restore file zip undo removed bin deleted bring back lost trash',
      kind: EntryKind.setting,
      features: ['system-8', 'saved-9'],
      order: 63,
    ),
    Entry(
      'About yfgo',
      Ph.info,
      '/about',
      words: 'version licence log help bug github',
      kind: EntryKind.setting,
      order: 901,
    ),
  ],
);
