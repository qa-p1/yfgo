import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/entries.dart';
import '../core/fake.dart';
import '../core/leave.dart';
import '../core/page.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../search/search.dart';
import '../world/files.dart';
import '../world/ways.dart';
import 'avoid_page.dart';
import 'directions.dart';
import 'directions_page.dart';
import 'fare_page.dart';
import 'files_page.dart';
import 'next_card.dart';
import 'stops_view.dart';
import 'trip.dart';
import 'way_page.dart';
import 'when_page.dart';

/// The pages, tools and settings of this folder.
final directionsPart = PartOfApp(
  routes: [
    yfRoute('/directions', (context, state) {
      final ask = state.extra;
      return ask is DirectionsAsk ? DirectionsPage(ask: ask) : const AskTarget();
    }),
    yfRoute('/go', (context, state) {
      final q = state.uri.queryParameters;
      return GoPage(role: q['to'] == 'work' ? 'work' : 'home', start: q['start'] == '1');
    }),
    yfRoute('/directions/way', (context, state) {
      final x = state.extra;
      return switch (x) {
        (final YfWay way, final String title) => WayPage(way: Way(way), title: title),
        (final YfWay way, final String title, final String from) => WayPage(
          way: Way(way, from: from),
          title: title,
        ),
        _ => const AskTarget(),
      };
    }),
    yfRoute('/directions/avoid', (context, state) {
      final x = state.extra;
      return AvoidPage(trip: x is TripKey ? x : null);
    }),
    yfRoute('/directions/when', (context, state) {
      final x = state.extra;
      return x is TripKey ? WhenPage(trip: x) : const AskTarget();
    }),
    yfRoute('/directions/stops', (context, state) {
      final x = state.extra;
      return x is TripKey ? StopsPage(trip: x) : const AskTarget(then: '/directions/stops');
    }),
    yfRoute('/directions/fare', (context, state) {
      final x = state.extra;
      return x is (Way, String, Point)
          ? FarePage(way: x.$1, to: x.$2, from: x.$3)
          : const AskTarget(then: '/directions/fare');
    }),
    yfRoute('/directions/files', (context, state) {
      final x = state.extra;
      return switch (x) {
        (final Way way, final String name) => FilesPage(way: way, name: name),
        (final Way way, final String name, final List<Spot> stops, final Spot to) => FilesPage(
          way: way,
          name: name,
          stops: stops,
          to: to,
        ),
        _ => const FilesPage(),
      };
    }),
    yfRoute('/file', (context, state) {
      final x = state.extra;
      return x is OpenedFile ? FilePage(file: x) : const FilesPage();
    }),
  ],
  entries: const [
    Entry(
      'Directions',
      Ph.path,
      '/directions',
      words: 'route way navigate go there car metro walk bicycle side by side leave at arrive by',
      kind: EntryKind.page,
      features: ['go-1', 'go-2', 'go-4', 'go-6', 'go-7', 'smart-9', 'smart-10'],
      order: 1,
    ),
    Entry(
      'Best order for many stops',
      Ph.path,
      '/directions/stops',
      words: 'stops deliveries errands tour salesman order optimise',
      features: ['go-3'],
      order: 20,
    ),
    Entry(
      'What to avoid',
      Ph.prohibit,
      '/directions/avoid',
      words: 'avoid tolls motorways ferries tunnels unpaved steep area',
      kind: EntryKind.setting,
      features: ['go-5'],
      order: 60,
    ),
    Entry(
      'Fair price for a ride',
      Ph.taxi,
      '/directions/fare',
      words: 'taxi auto rickshaw cab fare meter price driver detour',
      features: ['go-12'],
      order: 40,
    ),
    Entry(
      'Files',
      Ph.folderOpen,
      '/directions/files',
      words: 'gpx kml kmz geojson tcx fit open import export file track',
      features: ['go-14'],
      order: 70,
    ),
  ],
);

/// Directions without a target: asks for one first. [then] is the page that was wanted, which needs a way.
class AskTarget extends StatefulWidget {
  const AskTarget({super.key, this.then});
  final String? then;

  @override
  State<AskTarget> createState() => _AskTargetState();
}

class _AskTargetState extends State<AskTarget> {
  Spot? _to;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    if (!mounted) return;
    // `YFGO_TO=28.6129,77.2295,India Gate` opens directions to a place, for pictures.
    final own = Fake.on ? Platform.environment['YFGO_TO']?.split(',') : null;
    if (own != null && own.length == 3) {
      return setState(() => _to = Spot(at: (double.parse(own[1]), double.parse(own[0])), name: own[2]));
    }
    final s = await Search.pick(context, title: w('Where to?'));
    if (!mounted) return;
    s == null ? leave(context) : setState(() => _to = s);
  }

  @override
  Widget build(BuildContext context) => _to == null
      ? const SizedBox.shrink()
      : DirectionsPage(
          ask: DirectionsAsk(to: _to!),
          then: widget.then,
        );
}
