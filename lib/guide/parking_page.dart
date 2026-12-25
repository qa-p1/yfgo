import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/regions.dart';
import 'guide_service.dart';

/// A place to park with the walk to the target.
class ParkSpot {
  const ParkSpot(this.place, this.walk);
  final YfPlace place;

  /// Seconds on foot to the target.
  final double walk;

  Map<String, String> get _facts => {for (final (k, v) in place.more) k: v};

  /// What is known of it, in words. What it costs is always said, also when it is not known.
  List<String> get facts {
    final f = _facts;
    return [
      switch ((f['charge'], f['fee'])) {
        (final String c, _) => c,
        (_, 'no') => w('free'),
        (_, 'yes') => w('costs money'),
        _ => w('price not known'),
      },
      if (f['access'] == 'customers') w('for customers'),
      if (f['capacity'] case final c?) w('{n} places', {'n': c}),
      if (f['maxstay'] case final s?) w('at most {time}', {'time': s}),
      if (f['covered'] == 'yes') w('under a roof'),
      if (f['supervised'] == 'yes') w('watched'),
    ];
  }

  bool get closed => const {'private', 'no', 'permit'}.contains(_facts['access']);
  bool get free => _facts['fee'] == 'no';
}

/// Car parks around a target, the shortest walk first. A free one may be two minutes further.
Future<List<ParkSpot>> parkingNear(Engine e, Point to, YfStop stop, {double within = 900}) async {
  final near = await e.index?.near(
    lon: to.$1,
    lat: to.$2,
    only: const YfFilter(flags: [], open: false, kinds: ['parking']),
    within: within,
    most: 24,
    when: Clock.unix,
  );
  final l = <YfNear>[];
  for (final n in near ?? const <YfNear>[]) {
    // Many garages are on the map twice: as a building and as its entry.
    final twice = l.any(
      (x) =>
          x.place.name == n.place.name &&
          metresBetween((x.place.lon, x.place.lat), (n.place.lon, n.place.lat)) < (n.place.name.isEmpty ? 25 : 120),
    );
    if (!twice && !ParkSpot(n.place, 0).closed) l.add(n);
  }
  if (l.isEmpty) return const [];
  var walks = [for (final n in l) n.metres * 1.3 / 1.35];
  final roads = e.roads;
  if (roads != null && e.regions.isNotEmpty) {
    try {
      final t = await roads.table(
        stops: [to, for (final n in l) (n.place.lon, n.place.lat)],
        by: YfBy.walk,
        stop: stop,
      );
      final many = l.length + 1;
      walks = [
        for (var i = 1; i < many; i++)
          if (t[i * many].isFinite && t[i * many] >= 0) t[i * many] else walks[i - 1],
      ];
    } on YfError catch (e) {
      if (e.code == 'stopped') rethrow;
    }
  }
  final out = [for (final (i, n) in l.indexed) ParkSpot(n.place, walks[i])];
  double cost(ParkSpot p) => p.walk - (p.free ? 120 : 0);
  return out..sort((a, b) => cost(a).compareTo(cost(b)));
}

/// Parking near the target. During guidance the chosen one becomes the target, and the rest is walked.
class ParkingPage extends ConsumerStatefulWidget {
  const ParkingPage({super.key, required this.to});
  final Spot to;
  @override
  ConsumerState<ParkingPage> createState() => _ParkingPageState();
}

class _ParkingPageState extends ConsumerState<ParkingPage> with OnMap {
  final _latest = Latest();
  List<ParkSpot>? _all;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  Future<void> _ask() async {
    try {
      final e = await ref.read(engineProvider.future);
      final l = await _latest((stop) => parkingNear(e, widget.to.at, stop));
      if (!mounted) return;
      setState(() => _all = l);
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() {
    final l = _all ?? const [];
    hands.mark([
      Pin(widget.to.at, icon: 'flag', id: 'to', order: 99),
      for (final (i, x) in l.take(14).indexed)
        Pin((x.place.lon, x.place.lat), icon: 'parking', id: 'p$i', size: 0.8, order: 50 - i, spot: Spot.of(x.place)),
    ]);
    hands.fit([widget.to.at, for (final x in l.take(6)) (x.place.lon, x.place.lat)]);
  }

  Future<void> _take(ParkSpot s) async {
    final guide = ref.read(guideProvider);
    final p = Spot.of(s.place),
        spot = p.name.isEmpty ? Spot(at: p.at, name: w('Car park'), kind: 'parking', id: p.id) : p;
    if (guide == null) return Directions.open(context, spot, by: YfBy.car);
    ref.read(guideProvider.notifier).parkAt(spot);
    leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), l = _all;
    final me = ref.watch(meProvider.select((x) => x.at));
    return MapPage(
      head: PageTop(
        me != null && metresBetween(me, widget.to.at) < 25
            ? w('Parking near you')
            : w('Parking near {place}', {'place': widget.to.title}),
      ),
      children: [
        if (_failure case final f?)
          YfCard(
            child: Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
          )
        else if (l == null)
          Text(w('Looking'), style: YfType.body.copyWith(color: p.inkSoft))
        else if (l.isEmpty)
          YfEmpty(
            icon: Ph.letterCircleP,
            title: w('No car park is on the map here'),
            detail: w('Within 900 m nobody has written one down. That does not mean that there is none.'),
          )
        else ...[
          YfCard.rows([
            for (final x in l.take(14))
              YfRow(
                icon: Ph.letterCircleP,
                title: x.place.name.isEmpty ? w('Car park') : x.place.name,
                detail: large(x.facts.join(', ')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(Ph.personSimpleWalk, size: 15, color: p.inkSoft),
                    Text(m.time(x.walk), style: YfType.caption.copyWith(color: p.inkSoft)),
                  ],
                ),
                onTap: () => _take(x),
              ),
          ]),
          Text(
            w('From OpenStreetMap. Whether a place is free now is not known.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }
}
