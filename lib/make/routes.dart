import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import 'city_page.dart';
import 'own_look_page.dart';
import 'poster_page.dart';
import 'print_page.dart';
import 'run_page.dart';
import 'wall.dart';
import 'wall_page.dart';
import 'web_page.dart';

/// The pages, tools and settings of this folder.
final makePart = PartOfApp(
  routes: [
    yfRoute('/make/poster', (context, s) => PosterPage(spot: s.given<Spot>())),
    yfRoute('/print', (context, s) => PrintPage(spots: s.given<List<Spot>>() ?? [?s.given<Spot>()])),
    yfRoute('/make/party', (context, s) => PosterPage(spot: s.given<Spot>(), party: true)),
    yfRoute('/make/run', (context, s) => RunPage(spot: s.given<Spot>())),
    yfRoute('/make/look', (context, s) => const OwnLookPage()),
    yfRoute('/make/city', (context, s) => CityPage(spot: s.given<Spot>())),
    yfRoute('/make/wallpaper', (context, s) => WallPage(spot: s.given<Spot>())),
    yfRoute('/make/web', (context, s) => WebPage(spot: s.given<Spot>())),
  ],
  entries: const [
    Entry(
      'Print the map',
      Ph.printer,
      '/print',
      words: 'paper pdf a4 scale north sheet hike atlas',
      order: 69,
      features: ['pc-6'],
    ),
    Entry(
      'Poster',
      Ph.image,
      '/make/poster',
      words: 'print picture wall png pdf svg art gift',
      order: 70,
      features: ['make-1'],
    ),
    Entry(
      'Draw with your run',
      Ph.heart,
      '/make/run',
      words: 'heart star letters gps art strava jog shape',
      order: 71,
      features: ['make-2'],
    ),
    Entry(
      'Your own look',
      Ph.palette,
      '/make/look',
      words: 'colours colors theme style map photo design',
      order: 72,
      features: ['make-3'],
    ),
    Entry(
      'Map for a party',
      Ph.confetti,
      '/make/party',
      words: 'wedding invitation guests birthday small map',
      order: 73,
      features: ['make-4'],
    ),
    Entry(
      'City to print',
      Ph.cube,
      '/make/city',
      words: '3d model stl 3mf printer buildings',
      order: 74,
      features: ['make-5'],
    ),
    Entry(
      'Wallpaper',
      Ph.deviceMobile,
      '/make/wallpaper',
      words: 'background live screen day night',
      order: 75,
      features: ['make-6'],
    ),
    Entry(
      'Map for a website',
      Ph.globe,
      '/make/web',
      words: 'html embed page site shop directions',
      order: 76,
      features: ['make-7'],
    ),
  ],
  start: (ref) {
    final clock = WallClock(ref)..look();
    ref.listenManual(setting(wallSetting), (_, _) => clock.look());
  },
);
