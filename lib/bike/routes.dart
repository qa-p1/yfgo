import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/spot.dart';
import 'bike_page.dart';
import 'bikes_page.dart';
import 'kept_page.dart';
import 'record.dart';
import 'record_page.dart';
import 'sensors_page.dart';

/// The pages, tools and settings of this folder.
final bikePart = PartOfApp(
  start: (ref) => ref.read(recordProvider.notifier).goOn(),
  routes: [
    yfRoute('/bike', (context, state) => const BikePage()),
    yfRoute('/bikes', (context, state) => BikesPage(around: state.extra as Spot?)),
    yfRoute('/record', (context, state) => const RecordPage()),
    yfRoute('/record/kept', (context, state) => KeptPage(id: state.extra as String? ?? '')),
    yfRoute('/sensors', (context, state) => const SensorsPage()),
  ],
  entries: const [
    Entry(
      'Cycling',
      Ph.bicycle,
      '/bike',
      words: 'bike bicycle city road gravel mountain rider repair pump air stand water lock',
      features: ['bike-1', 'bike-5'],
      order: 28,
    ),
    Entry(
      'Shared bikes',
      Ph.bicycle,
      '/bikes',
      words: 'rent hire share free bikes docks station scooter',
      features: ['bike-4'],
      order: 29,
    ),
    Entry(
      'Record a ride',
      Ph.record,
      '/record',
      words: 'track tracker gps run walk speed climb splits kilometres workout strava',
      features: ['bike-6'],
      order: 27,
    ),
    Entry(
      'Heart rate and power',
      Ph.heartbeat,
      '/sensors',
      words: 'bluetooth strap sensor cadence watts pedals pulse',
      features: ['bike-7'],
      order: 62,
    ),
  ],
);
