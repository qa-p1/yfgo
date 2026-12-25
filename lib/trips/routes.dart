import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'bookings.dart';
import 'country_page.dart';
import 'fill_page.dart';
import 'money_page.dart';
import 'new_page.dart';
import 'pack_page.dart';
import 'stop_page.dart';
import 'story_page.dart';
import 'trips_page.dart';

/// The pages, tools and settings of this folder. What a page is about comes with it; opened without that, the plan is shown.
final tripsPart = PartOfApp(
  routes: [
    yfRoute('/trips', (context, s) => const TripsPage()),
    yfRoute('/trips/new', (context, s) => NewTripPage(id: s.given<String>())),
    yfRoute('/trips/stop', (context, s) => s.extra is String ? StopPage(id: s.extra! as String) : const TripsPage()),
    yfRoute('/trips/fill', (context, s) {
      final x = s.extra;
      return x is (String, int) ? FillPage(trip: x.$1, day: x.$2) : const TripsPage();
    }),
    yfRoute(
      '/trips/bookings',
      (context, s) => s.extra is String ? BookingsPage(trip: s.extra! as String) : const TripsPage(),
    ),
    yfRoute('/trips/book', (context, s) {
      final x = s.extra;
      return x is (String, String) ? BookingPage(trip: x.$1, id: x.$2) : const TripsPage();
    }),
    yfRoute(
      '/trips/money',
      (context, s) => s.extra is String ? MoneyPage(trip: s.extra! as String) : const TripsPage(),
    ),
    yfRoute('/trips/pay', (context, s) {
      final x = s.extra;
      return x is (String, String) ? PayPage(trip: x.$1, id: x.$2) : const TripsPage();
    }),
    yfRoute('/trips/pack', (context, s) => s.extra is String ? PackPage(trip: s.extra! as String) : const TripsPage()),
    yfRoute(
      '/trips/film',
      (context, s) => s.extra is String ? TripFilmPage(trip: s.extra! as String) : const TripsPage(),
    ),
    yfRoute(
      '/trips/paper',
      (context, s) => s.extra is String ? TripPaperPage(trip: s.extra! as String) : const TripsPage(),
    ),
    yfRoute('/trips/country', (context, s) => CountryPage(at: s.extra is Spot ? (s.extra! as Spot).at : null)),
  ],
  entries: const [
    Entry(
      'Trips',
      Ph.suitcaseRolling,
      '/trips',
      words: 'plan holiday travel days itinerary route bookings money split packing vacation fill my day',
      kind: EntryKind.page,
      features: ['trips-1', 'trips-2', 'trips-3', 'trips-4', 'trips-5', 'trips-6', 'trips-7', 'trips-8'],
      order: 4,
    ),
    Entry(
      'Good to know here',
      Ph.info,
      '/trips/country',
      words: 'country emergency number police ambulance plug voltage water tip tipping holiday currency',
      features: ['trips-9'],
      order: 47,
    ),
  ],
);
