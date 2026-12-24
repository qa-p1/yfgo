import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/page.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../world/rides.dart';
import 'departures_page.dart';
import 'metro_page.dart';
import 'ride_page.dart';
import 'riding.dart';
import 'tickets.dart';
import 'tickets_page.dart';
import 'wake_page.dart';

/// The pages, tools and settings of this folder.
final transitPart = PartOfApp(
  start: (ref) => ref.read(ridingProvider.notifier).goOn(),
  routes: [
    yfRoute('/ride', (context, state) {
      final x = state.extra;
      return switch (x) {
        (final Ride r, final Spot to) => RidePage(ride: r, to: to),
        _ => const RidePage(),
      };
    }),
    yfRoute('/wake', (context, state) => WakePage(to: state.extra as Spot?)),
    yfRoute('/departures', (context, state) => DeparturesPage(around: state.extra as Spot?)),
    yfRoute('/metro', (context, state) => const MetroPage()),
    yfRoute('/tickets', (context, state) => const TicketsPage()),
    yfRoute('/tickets/add', (context, state) {
      final x = state.extra;
      return switch (x) {
        (final String station, final Point? at) => AddTicketPage(station: station, at: at),
        _ => const AddTicketPage(),
      };
    }),
    yfRoute('/tickets/show', (context, state) {
      final x = state.extra;
      return x is Ticket ? TicketPage(ticket: x) : const TicketsPage();
    }),
  ],
  entries: const [
    Entry(
      'Leaves near you',
      Ph.clock,
      '/departures',
      words: 'departures metro bus tram train live times stop station next first last',
      features: ['transit-2', 'transit-5'],
      order: 10,
    ),
    Entry(
      'Metro map',
      Ph.subway,
      '/metro',
      words: 'underground subway network lines stations plan',
      features: ['transit-3'],
      order: 11,
    ),
    Entry(
      'Wake me before my stop',
      Ph.bell,
      '/wake',
      words: 'alarm sleep train bus metro get off',
      features: ['transit-4'],
      order: 12,
    ),
    Entry(
      'Tickets',
      Ph.ticket,
      '/tickets',
      words: 'ticket qr code pass gate boarding',
      features: ['transit-10'],
      order: 30,
    ),
  ],
);
