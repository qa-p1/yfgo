import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/tell.dart';
import '../core/weather.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import '../world/heights.dart';

/// A place for the sunset: how high the land covers the sky where the sun goes down.
typedef SunSpot = ({Spot spot, double metres, double covered, double score});

/// How good a place is: free sight to where the sun goes, near, known. 0 to 1.
double sunsetScore({
  required double covered,
  required double metres,
  required double known,
  required String kind,
  bool rise = false,
}) {
  final open = (1 - covered / 4).clamp(0.0, 1.0), near = 1 / (1 + metres / 9000);
  final fit = switch (kind) {
    'viewpoint' => 1.0,
    'peak' || 'beach' || 'fort' => 0.85,
    'lake' || 'water' => 0.7,
    _ => 0.5,
  };
  return open * 0.4 + near * 0.25 + fit * 0.2 + known.clamp(0, 1) * 0.15;
}

/// Where to stand for the sunset or the sunrise, and when to leave.
class SunsetPage extends ConsumerStatefulWidget {
  const SunsetPage({super.key});
  @override
  ConsumerState<SunsetPage> createState() => _SunsetPageState();
}

class _SunsetPageState extends ConsumerState<SunsetPage> with OnMap {
  late final Point _at = ref.read(meProvider).at ?? hands.middle;
  late final YfZone _zone = yfZone(lon: _at.$1, lat: _at.$2, when: Clock.unix);
  bool _rise = false;
  List<SunSpot>? _spots;
  AppFailure? _failure;
  int _run = 0;

  late (int when, double way)? _sun = _next();

  /// The next one that comes, today or tomorrow.
  (int, double)? _next() {
    final day = (Clock.unix + _zone.offset) ~/ 86400;
    for (final d in [day, day + 1]) {
      final s = yfSunDay(lon: _at.$1, lat: _at.$2, date: d),
          t = _rise ? s.rise : s.set_,
          a = _rise ? s.riseAt : s.setAt;
      if (t != null && a != null && t > Clock.unix) return (t, a);
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  List<String> get overlays => const ['pins', 'dots', 'lines'];

  Future<void> _ask() async {
    final sun = _sun, run = ++_run;
    if (sun == null) return;
    setState(() {
      _spots = null;
      _failure = null;
    });
    try {
      final l = await placesAt(
        ref,
        _at,
        kinds: const ['viewpoint', 'peak', 'beach', 'lake', 'water', 'fort', 'park', 'monument'],
        within: 25000,
        most: 160,
        whole: false,
      );
      if (!mounted || run != _run) return;
      final h = await ref.sure(heightsProvider.future);
      if (!mounted) return;
      final client = ref.read(clientProvider), best = <SunSpot>[];
      // A list of shops calls a travel agency "Beach". Only the map and the encyclopedia know real hills and beaches.
      final few = l.where((n) => n.place.name.isNotEmpty && realNature(n.place)).toList()
        ..sort(
          (a, b) => sunsetScore(
            covered: 0,
            metres: b.metres,
            known: b.place.known,
            kind: b.place.kind,
          ).compareTo(sunsetScore(covered: 0, metres: a.metres, known: a.place.known, kind: a.place.kind)),
        );
      for (final n in few.take(24)) {
        final p = (n.place.lon, n.place.lat), line = [p, goFrom(p, sun.$2, 6000)];
        var covered = 0.0;
        try {
          for (final x in await h.missing(line: line)) {
            final b = await loadHeight(client, x.z, x.x, x.y);
            if (b != null) await h.give(z: x.z, x: x.x, y: x.y, picture: b);
          }
          final up = await h.profile(line: line, most: 80);
          if (up.isNotEmpty) {
            final eye = up.first.height + 2;
            for (final q in up) {
              if (q.along < 120) continue;
              covered = math.max(covered, math.atan2(q.height - eye, q.along) * 180 / math.pi);
            }
          }
        } on Object catch (e) {
          Log.warn('sunset', e);
        }
        if (!mounted || run != _run) return;
        best.add((
          spot: Spot.of(n.place),
          metres: n.metres,
          covered: covered,
          score: sunsetScore(covered: covered, metres: n.metres, known: n.place.known, kind: n.place.kind),
        ));
      }
      best.sort((a, b) => b.score.compareTo(a.score));
      setState(() => _spots = best.take(12).toList());
      redraw();
      if (best.isNotEmpty) hands.fit([_at, for (final s in best.take(6)) s.spot.at], most: 14);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped && run == _run) setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() {
    final l = _spots ?? const <SunSpot>[], sun = _sun;
    showSpots(hands, [for (final s in l) s.spot]);
    hands.put(
      'lines',
      collection([
        if (sun != null)
          for (final s in l.take(3)) lineOf([s.spot.at, goFrom(s.spot.at, sun.$2, 1500)], const {'w': 3, 'o': 0.7}),
      ]),
    );
  }

  /// When to leave: the way with some air, and a quarter of an hour to choose a good spot.
  int _leave(double metres) {
    final by = metres < 1800 ? metres * 1.3 / 1.25 : 420 + metres * 1.4 / 7.5;
    return (_sun!.$1 - by - 900).round();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), sun = _sun, l = _spots;
    final sky = sun == null ? null : ref.watch(weatherProvider(weatherAt(_at))).value?.at(sun.$1);
    final clouds = sky?.clouds;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(_rise ? w('Best sunrise') : w('Best sunset')),
          Text(
            sun == null
                ? w('The sun does not do that here in these days.')
                : [
                    w(_rise ? 'The sun comes up at {t}, {in}' : 'The sun goes down at {t}, {in}', {
                      't': a.hour(sun.$1, zone: _zone.offset),
                      'in': w('in the {wind}', {'wind': wind(sun.$2)}),
                    }),
                    if (clouds != null)
                      clouds < 20
                          ? w('clear sky')
                          : clouds < 75
                          ? w('some clouds, good colours')
                          : w('thick clouds'),
                  ].join(', '),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        YfSegmented<bool>(
          values: const [false, true],
          labels: [w('Sunset'), w('Sunrise')],
          value: _rise,
          onChanged: (x) {
            _rise = x;
            setState(() => _sun = _next());
            _ask();
          },
        ),
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.cloudSlash, action: w('Try again'), onAction: _ask)
        else if (l == null && sun != null)
          const RowsComing(rows: 5)
        else if (l != null && l.isEmpty)
          CalmCard(w('No good spot is known around here.'), icon: Ph.sunHorizon)
        else if (l != null)
          RowsCard([
            for (final s in l)
              PlaceRow(
                s.spot,
                metres: s.metres,
                more: [
                  s.covered < 1 ? w('free sight') : w('hills hide the last {n}°', {'n': s.covered.round()}),
                  if (_leave(s.metres) > Clock.unix)
                    w('leave by {t}', {'t': a.hour(_leave(s.metres), zone: _zone.offset)})
                  else
                    w('leave now'),
                ].join(', '),
                trailing: _leave(s.metres) - 600 > Clock.unix
                    ? YfIconButton(
                        icon: Ph.bell,
                        label: w('Remind me'),
                        onTap: () async {
                          final ok = await Tell.ask();
                          if (!context.mounted) return;
                          if (!ok) return showYfToast(context, w('Notifications are switched off for yfgo.'));
                          await Tell.at(
                            TellId.of('sun${s.spot.at}'),
                            _leave(s.metres) - 600,
                            w('Time to go to {name}', {'name': s.spot.title}),
                            w('The sun waits for nobody.'),
                          );
                          if (context.mounted) showYfToast(context, w('yfgo tells you when to leave.'));
                        },
                      )
                    : null,
                onTap: () => context.push('/place', extra: s.spot),
              ),
          ]),
        Text(
          w('Counted from the heights of the land. Houses and trees may still stand in the way.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
