import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'driver_page.dart';
import 'holidays_page.dart';
import 'pray_page.dart';
import 'street_page.dart';
import 'water_page.dart';

/// The pages, tools and settings of this folder.
final localPart = PartOfApp(
  routes: [
    yfRoute('/driver', (context, s) => DriverPage(spot: s.given<Spot>() ?? const Spot(at: (0, 0)))),
    yfRoute('/water', (context, s) => const WaterPage()),
    yfRoute('/pray', (context, s) => const PrayPage()),
    yfRoute('/street', (context, s) => const StreetPage()),
    yfRoute('/holidays', (context, s) => const HolidaysPage()),
  ],
  entries: const [
    Entry(
      'Water, toilets, a seat',
      Ph.drop,
      '/water',
      words: 'drinking water toilet washroom bathroom bench wifi free',
      order: 11,
      features: ['local-8'],
    ),
    Entry(
      'Street food and markets',
      Ph.forkKnife,
      '/street',
      words: 'stall chai market bazaar snack night',
      order: 45,
      features: ['local-7'],
    ),
    Entry(
      'Places to pray',
      Ph.handsPraying,
      '/pray',
      words: 'temple mosque church gurdwara synagogue qibla namaz prayer times mandir masjid',
      order: 46,
      features: ['local-6'],
    ),
    Entry(
      'Festivals and holidays',
      Ph.confetti,
      '/holidays',
      words: 'bank holiday closed festival rally diwali eid christmas',
      order: 47,
      features: ['local-5'],
    ),
  ],
);
