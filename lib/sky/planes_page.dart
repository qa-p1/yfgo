import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';

/// A plane in the air.
class Plane {
  const Plane({
    required this.id,
    required this.at,
    this.flight = '',
    this.type = '',
    this.sign = '',
    this.high,
    this.speed,
    this.way,
    this.climbs = 0,
  });
  final String id, flight, type, sign;
  final Point at;

  /// Metres, metres a second, degrees.
  final double? high, speed, way;

  /// Metres a minute, less than 0 when it goes down.
  final double climbs;

  String get title => flight.isNotEmpty ? flight : (sign.isNotEmpty ? sign : id.toUpperCase());
}

/// The answer of adsb.lol or adsb.fi, in feet and knots.
List<Plane> readPlanes(Object? json) => [
  if (json is Map && (json['ac'] ?? json['aircraft']) is List)
    for (final x in ((json['ac'] ?? json['aircraft'])! as List).whereType<Map<Object?, Object?>>())
      if ((x['lon'], x['lat']) case (final num lon, final num lat))
        if (x['alt_baro'] != 'ground')
          Plane(
            id: '${x['hex'] ?? ''}',
            at: (lon.toDouble(), lat.toDouble()),
            flight: '${x['flight'] ?? ''}'.trim(),
            type: '${x['desc'] ?? x['t'] ?? ''}',
            sign: '${x['r'] ?? ''}',
            high: ((x['alt_geom'] ?? x['alt_baro']) as Object?) is num
                ? ((x['alt_geom'] ?? x['alt_baro'])! as num) * 0.3048
                : null,
            speed: x['gs'] is num ? (x['gs']! as num) * 0.514444 : null,
            way: ((x['track'] ?? x['true_heading']) as num?)?.toDouble(),
            climbs: ((x['baro_rate'] as num?) ?? 0) * 0.3048,
          ),
];

/// Where the plane is so many seconds later when it flies on straight.
Point planeAfter(Plane p, double seconds) =>
    p.way == null || p.speed == null ? p.at : goFrom(p.at, p.way!, p.speed! * seconds);

/// The planes above you. A tap on one says which it is.
class PlanesPage extends ConsumerStatefulWidget {
  const PlanesPage({super.key});
  @override
  ConsumerState<PlanesPage> createState() => _PlanesPageState();
}

class _PlanesPageState extends ConsumerState<PlanesPage> with OnMap {
  List<Plane>? _all;
  AppFailure? _failure;
  String _open = '';

  /// The first service did not answer.
  bool _second = false;
  Timer? _ask, _move;
  final _since = Stopwatch();
  late final Point _at = ref.read(meProvider).at ?? hands.middle;

  @override
  List<String> get overlays => const ['planes', 'lines'];

  @override
  void initState() {
    super.initState();
    _bring();
    // The service is free: it is asked four times a minute at most, and between the answers the planes fly on by themselves.
    _ask = Timer.periodic(const Duration(seconds: 15), (_) => onTop ? _bring() : null);
    _move = Timer.periodic(const Duration(seconds: 1), (_) => redraw());
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? hands.fly(_at, zoom: 8.6, pitch: 0) : null);
  }

  @override
  void dispose() {
    _ask?.cancel();
    _move?.cancel();
    super.dispose();
  }

  Future<void> _bring() async {
    final at = rounded(_at.$1, _at.$2), client = ref.read(clientProvider);
    // The next one is asked when the one before does not answer.
    final from = [
      Uri.https('api.adsb.lol', '/v2/point/${at.$2}/${at.$1}/60'),
      Uri.https('opendata.adsb.fi', '/api/v2/lat/${at.$2}/lon/${at.$1}/dist/60'),
    ];
    try {
      Object? json;
      for (final u in from.skip(_second ? 1 : 0)) {
        try {
          final a = await client.get(u, why: Why.sky);
          if (a.status == 200) json = a.json;
        } on OnlyOffline {
          rethrow;
        } on Object catch (e) {
          if (AppFailure.of(e).stopped) rethrow;
        }
        if (json != null) break;
        _second = true;
      }
      if (json == null) throw AppFailure('net', w('The planes cannot be asked for now.'));
      if (!mounted) return;
      setState(() {
        _all = readPlanes(json);
        _failure = null;
      });
      _since
        ..reset()
        ..start();
      redraw();
    } on Object catch (e) {
      final f = AppFailure.of(e);
      if (mounted && !f.stopped && _all == null) setState(() => _failure = f);
    }
  }

  double get _late => _since.elapsedMilliseconds / 1000;

  @override
  void drawOnMap() {
    final l = _all ?? const <Plane>[], t = _late.clamp(0, 40).toDouble();
    hands.put(
      'planes',
      collection([
        for (final p in l) pointAt(planeAfter(p, t), {'d': p.way ?? 0, 'n': p.title}),
      ]),
    );
    final o = l.where((p) => p.id == _open).firstOrNull;
    hands.put(
      'lines',
      collection([
        if (o != null && o.way != null) lineOf([planeAfter(o, t), planeAfter(o, t + 300)], const {'w': 2.5, 'o': 0.6}),
      ]),
    );
  }

  @override
  bool onMapTap(MapTap tap) {
    final l = [...?_all], cam = hands.cam.value;
    if (l.isEmpty || cam == null) return false;
    double far(Plane p) => metresBetween(planeAfter(p, _late), tap.at);
    l.sort((a, b) => far(a).compareTo(far(b)));
    if (far(l.first) > 78271.5 / (1 << cam.zoom.floor()) * 44) return false;
    setState(() => _open = l.first.id);
    redraw();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final l = [...?_all]..sort((x, y) => metresBetween(_at, x.at).compareTo(metresBetween(_at, y.at)));
    final open = l.where((x) => x.id == _open).firstOrNull;
    String about(Plane x) => [
      if (x.high case final h?) w('{n} high', {'n': a.height(h)}),
      if (x.speed case final s?) '${a.speed(s)} ${a.speedWord}',
      if (x.way case final d?) w('to the {wind}', {'wind': wind(d)}),
    ].join(', ');
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Planes above you')),
          Text(
            _failure != null
                ? _failure!.say
                : _all == null
                ? w('Looking up …')
                : l.isEmpty
                ? w('No plane is heard here now.')
                : wn(l.length, 'One plane within 110 km', '{n} planes within 110 km'),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (open != null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Text(open.title, style: YfType.heading.copyWith(color: p.ink)),
                if (open.type.isNotEmpty) Text(open.type, style: YfType.strong.copyWith(color: p.ink)),
                Text(
                  [
                    about(open),
                    if (open.climbs > 60) w('climbing') else if (open.climbs < -60) w('going down'),
                  ].join(', '),
                  style: YfType.body.copyWith(color: p.inkSoft),
                ),
                if (open.flight.isNotEmpty)
                  YfQuietButton(
                    label: w('From where to where?'),
                    icon: Ph.arrowSquareOut,
                    onTap: () => openOut(context, 'https://adsb.lol/?icao=${open.id}'),
                  ),
              ],
            ),
          ),
        if (_all == null && _failure == null) const RowsComing(),
        if (l.isNotEmpty)
          YfCard.rows([
            for (final x in l.take(25))
              YfRow(
                icon: Ph.airplane,
                title: [x.title, x.type].where((s) => s.isNotEmpty).join(', '),
                detail: '${a.way(metresBetween(_at, x.at))}, ${about(x)}',
                onTap: () {
                  setState(() => _open = x.id);
                  redraw();
                  hands.fly(planeAfter(x, _late), zoom: 9.5, pitch: 0);
                },
              ),
          ]),
        Text(
          w('Heard by volunteers of adsb.lol and adsb.fi. Where nobody listens, planes are missing.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
