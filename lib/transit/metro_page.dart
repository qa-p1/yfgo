import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/transit.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/hands.dart' show MapTap;
import '../map/on_map.dart';
import '../map/style.dart' show hex;
import '../map/yf_map.dart';
import '../world/area_online.dart';
import '../world/ride_view.dart';
import '../world/rides.dart';

class Station {
  const Station(this.name, this.at, {this.id = ''});
  final String name, id;
  final Point at;
  Spot get spot => Spot(at: at, name: name, kind: 'metro', source: 'gtfs');
}

/// The whole network as a clean map. Two taps say how to get from one station to another.
class MetroPage extends ConsumerStatefulWidget {
  const MetroPage({super.key});
  @override
  ConsumerState<MetroPage> createState() => _MetroPageState();
}

class _MetroPageState extends ConsumerState<MetroPage> with OnMap {
  final _latest = Latest();
  late final PageLook _look = ref.read(pageLook.notifier);
  List<YfNetLine> _lines = const [];
  List<Station> _stations = const [];
  Station? _a, _b;
  List<Ride>? _rides;
  AppFailure? _failure;
  (int, int)? _day;
  bool _ready = false, _guessed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look.set('Metro'));
    _open();
  }

  @override
  void dispose() {
    _latest.stop();
    final look = _look;
    Future.microtask(() => look.set(''));
    super.dispose();
  }

  Future<void> _open() async {
    final at = ref.read(meProvider).at ?? hands.middle, t = await ref.sure(timesProvider.future);
    var lines = const <YfNetLine>[];
    if (t != null) {
      lines = await t.network(classes: const [YfClass.metro, YfClass.tram]);
      // A town without a metro has a map of its trains.
      if (lines.isEmpty) lines = await t.network(classes: const [YfClass.train]);
    }
    if (!mounted) return;
    if (lines.isEmpty) {
      // The lines of the map, which are inside the app, also for cities without a timetable.
      final l = await (await ref.sure(linesProvider.future))?.network(classes: const [YfClass.metro, YfClass.tram]);
      // Of the whole world: only the town here.
      bool here(YfNetLine x) => x.stops.any((s) => metresBetween(at, (s.lon, s.lat)) < 30000);
      lines = [...?l?.where(here)];
      _guessed = lines.isNotEmpty;
    }
    if (!mounted) return;
    final all = <String, Station>{
      for (final l in lines)
        for (final s in l.stops) s.name: Station(s.name, (s.lon, s.lat), id: s.id),
    };
    if (all.isEmpty) {
      // Without a timetable the stations of the map are there, and the lines that the map itself draws.
      final index = await ref.read(areaOnlineProvider).index(at);
      for (final n
          in await index?.near(
                lon: at.$1,
                lat: at.$2,
                only: const YfFilter(flags: [], open: false, kinds: ['metro']),
                within: 25000,
                most: 300,
                when: Clock.unix,
              ) ??
              const <YfNear>[]) {
        if (n.place.name.isNotEmpty)
          all.putIfAbsent(n.place.name, () => Station(n.place.name, (n.place.lon, n.place.lat)));
      }
    }
    if (!mounted) return;
    setState(() {
      _lines = lines;
      _stations = all.values.toList()..sort((a, b) => metresBetween(at, a.at).compareTo(metresBetween(at, b.at)));
      _ready = true;
      if (_stations.isNotEmpty && metresBetween(at, _stations.first.at) < 3000) _a = _stations.first;
    });
    redraw();
  }

  @override
  List<String> get overlays => const ['metro', 'dots'];

  @override
  void drawOnMap() {
    _look.set('Metro');
    _draw();
    final l = _stations.take(9).toList();
    if (l.length > 1) hands.fit([for (final s in l) s.at], most: 13.6);
  }

  void _draw() {
    final p = context.yf, dark = p.isDark;
    // Where lines meet, one name is enough.
    final seen = <String>{};
    hands
      ..put(
        'metro',
        collection([
          for (final l in _lines) lineOf(pointsOf(l.line), {'c': hex(lineColour(l.vehicle, p))}),
          for (final l in _lines)
            for (final s in l.stops)
              pointAt((s.lon, s.lat), {'c': hex(lineColour(l.vehicle, p)), if (seen.add(s.name)) 'n': s.name}),
          if (_lines.isEmpty)
            for (final s in _stations) pointAt(s.at, {'c': dark ? '#7CB8F2' : '#2F6FED', 'n': s.name}),
        ]),
      )
      ..put(
        'dots',
        collection([
          for (final s in [?_a, ?_b]) pointAt(s.at, {'r': 9}),
        ]),
      );
  }

  @override
  bool onMapTap(MapTap tap) {
    if (_stations.isEmpty) return false;
    final near = _stations.reduce((a, b) => metresBetween(tap.at, a.at) < metresBetween(tap.at, b.at) ? a : b);
    // As wide as a finger on this zoom.
    final reach = 156543 / (1 << (hands.cam.value?.zoom ?? 13).floor()) * 40;
    if (metresBetween(near.at, tap.at) > reach) return false;
    _tap(near);
    return true;
  }

  void _tap(Station s) {
    setState(() {
      if (_a == null || _b != null) {
        _a = _b ?? s;
        _b = _a == s ? null : s;
      } else if (_a!.name != s.name) {
        _b = s;
      }
      _rides = null;
      _failure = null;
    });
    _draw();
    if (_b != null) _plan();
  }

  Future<void> _plan() async {
    final a = _a!, b = _b!, f = ref.read(rideFinderProvider);
    try {
      final l = await _latest((stop) => f.find(f.ask(a.at, b.at), stop));
      if (!mounted) return;
      final t = await ref.sure(timesProvider.future);
      final d = a.id.isEmpty || t == null ? null : await t.firstLast(stop: a.id, when: Clock.unix);
      if (!mounted) return;
      setState(() {
        _rides = l;
        _day = d == null || d.isEmpty
            ? null
            : (
                d.map((x) => x.first.toInt()).reduce((x, y) => x < y ? x : y),
                d.map((x) => x.last.toInt()).reduce((x, y) => x > y ? x : y),
              );
      });
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), a = _a, b = _b, r = _rides?.firstOrNull;
    // Between two stations: without the walks at both ends.
    final parts = [...?r?.rides];
    return MapPage(
      head: PageTop(w('Metro map')),
      children: [
        if (!_ready)
          Text(w('Looking'), style: YfType.body.copyWith(color: p.inkSoft))
        else if (_stations.isEmpty)
          YfEmpty(
            icon: Ph.subway,
            title: w('No metro is known here'),
            detail: w('Within 25 km there is no station on the map.'),
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a == null
                          ? w('Tap two stations')
                          : b == null
                          ? w('From {place}. Tap another station.', {'place': a.name})
                          : w('From {place}', {'place': a.name}),
                      style: YfType.caption.copyWith(color: p.inkSoft),
                    ),
                    if (b != null) Text(b.name, style: YfType.heading.copyWith(color: p.ink)),
                  ],
                ),
              ),
              if (parts.isNotEmpty)
                Text(
                  m.time((parts.last.arrive - parts.first.leave).toDouble()),
                  style: YfType.headline.copyWith(color: p.ink),
                ),
            ],
          ),
          if (_failure case final f?) Text(f.say, style: YfType.body.copyWith(color: p.warn)),
          if (parts.isNotEmpty) ...[
            YfCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  for (final x in parts)
                    Row(
                      spacing: 14,
                      children: [
                        Icon(classIcon(x.vehicle!), size: 24, color: lineColour(x.vehicle!, p)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                w('{line} to {stop}', {'line': lineName(x.vehicle!), 'stop': x.stops.last.name}),
                                style: YfType.strong.copyWith(color: p.ink),
                              ),
                              Text(
                                [
                                  wn(x.stops.length - 1, '{n} stop', '{n} stops'),
                                  if (x.sign.isNotEmpty) w('direction {sign}', {'sign': x.sign}),
                                ].join(', '),
                                style: YfType.caption.copyWith(color: p.inkSoft),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  Text(
                    [
                      if (r!.price case final x?) w('About {price}', {'price': Money(r.currency).say(x, m)}),
                      if (_day case final d?) w('First train {a}, last {b}', {'a': m.hour(d.$1), 'b': m.hour(d.$2)}),
                      if (r.rough || r.guessed) w('No exact minutes are known'),
                    ].join('. '),
                    style: YfType.caption.copyWith(color: p.inkSoft),
                  ),
                ],
              ),
            ),
            YfPrimaryButton(
              label: w('Lead me there'),
              icon: PhFill.navigationArrow,
              onTap: () => Directions.open(context, b!.spot, by: YfBy.transit),
            ),
          ],
          YfQuietButton(
            label: w('What leaves now'),
            icon: Ph.clock,
            onPage: true,
            onTap: () => context.push('/departures', extra: a?.spot),
          ),
          if (_guessed)
            Text(
              w('The lines are from OpenStreetMap. Nobody publishes a timetable here that yfgo can read.'),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          if (_lines.isEmpty)
            Text(
              w('No timetable is saved here. The stations are those of the map, and the times come from the internet.'),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
        ],
      ],
    );
  }
}
