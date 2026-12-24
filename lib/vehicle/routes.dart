import 'package:yf_kit/yf_kit.dart';

import '../core/country.dart';
import '../core/entries.dart';
import '../core/page.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../world/ways.dart';
import 'charge_page.dart';
import 'chargers_page.dart';
import 'edit_page.dart';
import 'fill_page.dart';
import 'fuel_page.dart';
import 'garage_page.dart';
import 'keys_page.dart';
import 'prices_page.dart';
import 'range_page.dart';

/// The pages, tools and settings of this folder.
final vehiclePart = PartOfApp(
  start: watchCountry,
  routes: [
    yfRoute('/garage', (context, state) => const GaragePage()),
    yfRoute('/garage/edit', (context, state) => EditPage(id: state.extra as String?)),
    yfRoute(
      '/garage/fill',
      (context, state) => state.extra is String ? FillPage(id: state.extra! as String) : const GaragePage(),
    ),
    yfRoute(
      '/garage/range',
      (context, state) => state.extra is String ? RangePage(id: state.extra! as String) : const GaragePage(),
    ),
    yfRoute('/garage/prices', (context, state) => const PricesPage()),
    yfRoute('/chargers', (context, state) => const ChargersPage()),
    yfRoute('/charging', (context, state) {
      final x = state.extra;
      return x is (WayAsk, Spot) ? ChargePage(ask: x.$1, to: x.$2) : const ChargersPage();
    }),
    yfRoute('/fuel', (context, state) => FuelPage(line: state.extra as List<Point>?)),
    yfRoute('/keys', (context, state) => const KeysPage()),
  ],
  entries: const [
    Entry(
      'Your vehicles',
      Ph.garage,
      '/garage',
      words: 'garage car motorbike truck van size height width weight fuel book service use range tank battery',
      kind: EntryKind.page,
      features: ['go-10', 'go-11', 'vehicle-4', 'vehicle-5', 'vehicle-6'],
      order: 30,
    ),
    Entry(
      'Chargers',
      Ph.chargingStation,
      '/chargers',
      words: 'charging station electric ev plug ccs type 2 chademo kw',
      features: ['vehicle-1', 'vehicle-2'],
      order: 45,
    ),
    Entry(
      'Fuel prices',
      Ph.gasPump,
      '/fuel',
      words: 'cheapest petrol diesel gas litre station price',
      features: ['vehicle-3'],
      order: 46,
    ),
    Entry('Keys', Ph.key, '/keys', words: 'tomtom traffic open charge map key api', kind: EntryKind.setting, order: 80),
  ],
);
