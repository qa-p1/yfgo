import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/visits.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import 'diary.dart';

/// Everything that was ever passed, as clear ground. Made once and kept until the diary changes.
final fogProvider = FutureProvider<YfFog>((ref) async {
  ref.watch(diaryProvider);
  final files = ref.watch(diaryFilesProvider), fog = await YfFog.default_();
  for (final day in await files.days()) {
    for (final l in linesOf(await files.read(day))) {
      await fog.clear(line: l, wide: 35);
    }
  }
  return fog;
});

/// The ways of a day without jumps: a train under the ground or a night does not clear a straight line through the city.
List<List<Point>> linesOf(List<Seen> l) {
  final out = <List<Point>>[];
  Seen? last;
  for (final s in l) {
    if (s.off > 120) continue;
    final far = last == null ? 0.0 : metresBetween(last.at, s.at), time = last == null ? 0.0 : s.when - last.when;
    if (last == null || far > 1200 || time > 1800 && far > 300 || time > 0 && far / time > 60) {
      out.add([s.at]);
    } else if (far > 4) {
      out.last.add(s.at);
    }
    last = s;
  }
  return out;
}

/// The map under fog, and the walks that cleared it.
class FogPage extends ConsumerStatefulWidget {
  const FogPage({super.key});
  @override
  ConsumerState<FogPage> createState() => _FogPageState();
}

class _FogPageState extends ConsumerState<FogPage> with OnMap {
  final _run = Latest();
  Timer? _rest;
  YfKnown? _known;
  double _km2 = 0;
  AppFailure? _failure;
  late final Point _at = ref.read(meProvider).at ?? hands.middle;

  @override
  void initState() {
    super.initState();
    hands.resting.addListener(_moved);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      hands.fly(_at, zoom: 13.4, pitch: 0);
      _count();
    });
  }

  @override
  void dispose() {
    hands.resting.removeListener(_moved);
    _rest?.cancel();
    _run.stop();
    super.dispose();
  }

  void _moved() {
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 160), redraw);
  }

  @override
  List<String> get overlays => const ['fog'];

  int _draws = 0;

  @override
  void drawOnMap() => unawaited(_draw());

  Future<void> _draw() async {
    final run = ++_draws, cam = hands.cam.value;
    final (west, south, east, north) = hands.seen;
    if (cam == null) return;
    final fog = await ref.read(fogProvider.future);
    // Some more than is seen, so that a small push shows no edge.
    final w = east - west, h = north - south;
    final b = YfBounds(west: west - w, south: south - h, east: east + w, north: north + h);
    final holes = await fog.rings(bounds: b, zoom: cam.zoom.round().clamp(3, 17));
    if (!mounted || !onTop || run != _draws) return;
    hands.put(
      'fog',
      collection([
        shapeOf([
          const [(-179.9, -84), (179.9, -84), (179.9, 84), (-179.9, 84), (-179.9, -84)],
          ...holes,
        ]),
      ]),
    );
  }

  /// How much of the streets around here is known.
  Future<void> _count() async {
    try {
      final fog = await ref.read(fogProvider.future);
      if (!mounted) return;
      final km2 = await fog.km2();
      if (!mounted) return;
      setState(() => _km2 = km2);
      final roads = await streetsAt(ref, _at);
      final k = await _run((stop) async {
        final r = await roads.reach(from: _at, by: YfBy.walk, wish: YfWish.fast, seconds: 2400, stop: stop);
        return fog.streets(streets: [for (final s in await r.streets()) pointsOf(s.line)]);
      });
      if (mounted) setState(() => _known = k);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(fogProvider, (_, _) => redraw());
    final p = context.yf, a = ref.watch(amountsProvider), k = _known;
    final share = k == null || k.all == 0 ? null : k.known / k.all;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(w('Fog of the city')),
          if (share != null)
            Row(
              spacing: 12,
              children: [
                Text(
                  '${a.number(share * 100, share < 0.1 ? 1 : 0)}%',
                  style: YfType.headline.copyWith(color: p.ink, fontSize: 40),
                ),
                Expanded(
                  child: Text(
                    w('of the streets within a 40 minute walk are known to you: {a} of {b}.', {
                      'a': a.way(k!.known),
                      'b': a.way(k.all),
                    }),
                    style: YfType.body.copyWith(color: p.inkSoft),
                  ),
                ),
              ],
            )
          else
            Text(_failure?.say ?? w('Counting the streets …'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        if (_km2 == 0)
          CalmCard(
            w('Everything is still under fog.'),
            icon: Ph.cloudFog,
            detail: ref.watch(setting(diaryOn))
                ? w('Go out for a walk, and it lifts.')
                : w('The diary lifts it. Switch it on, or bring your Google Timeline.'),
          )
        else
          Text(
            w('You have lifted {n} of fog in all.', {'n': a.area(_km2 * 1e6)}),
            style: YfType.body.copyWith(color: p.ink),
          ),
      ],
    );
  }
}

/// Work that must not hold up the screen.
Future<R> aside<R>(R Function() work) => kIsWeb ? Future.sync(work) : Isolate.run(work);
