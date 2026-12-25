import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/pick_first.dart';
import '../core/weather.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/style.dart';
import '../world/ways.dart';
import 'guide_service.dart';

/// The weather at a point of the way at the minute one passes it.
class RainAt {
  const RainAt({required this.at, required this.metres, required this.when, this.hour});
  final Point at;
  final double metres;
  final int when;

  /// Null when nobody knows it.
  final WeatherHour? hour;
  bool get wet => hour?.wet ?? false;
}

/// The seconds after which one is at a point, by the turns: they know the slow and the quick parts.
double secondsAt(Way way, double metres) {
  final s = way.steps;
  for (var i = 0; i < s.length; i++) {
    final last = i + 1 >= s.length;
    final from = s[i].metres, to = last ? way.metres : s[i + 1].metres;
    if (metres >= to) continue;
    final a = s[i].seconds, b = last ? way.seconds : s[i + 1].seconds;
    return a + (b - a) * (to <= from ? 1 : (metres - from) / (to - from)).clamp(0, 1);
  }
  return way.seconds;
}

/// Up to twelve points of what is left of a way: the forecast is for 10 km, so closer ones would say the same.
List<RainAt> rainPoints(Way way, {double gone = 0, required int start}) {
  final left = way.metres - gone, n = (left / 8000).ceil().clamp(2, 12), before = secondsAt(way, gone);
  return [
    for (var i = 0; i <= n; i++)
      () {
        final m = gone + left * i / n;
        return RainAt(at: way.at(m).$1, metres: m - gone, when: start + (secondsAt(way, m) - before).round());
      }(),
  ];
}

/// One sentence: from where to where it rains, or that it stays dry.
String rainWords(List<RainAt> l, String Function(int) hour) {
  if (l.every((x) => x.hour == null)) return w('Nobody knows the weather that far ahead.');
  final a = l.indexWhere((x) => x.wet);
  if (a < 0) return w('It stays dry on the way.');
  final b = l.lastIndexWhere((x) => x.wet);
  if (a == 0 && b == l.length - 1) return w('It rains all the way.');
  if (a == b) return w('Some rain around {time}.', {'time': hour(l[a].when)});
  return w('Rain between {a} and {b}.', {'a': hour(l[a].when), 'b': hour(l[b].when)});
}

/// Rain on the way: at each point for the minute you are there.
class RainPage extends ConsumerStatefulWidget {
  const RainPage({super.key, required this.way, this.start = 0});
  final Way way;

  /// When it sets off, Unix seconds, 0 for now.
  final int start;
  @override
  ConsumerState<RainPage> createState() => _RainPageState();
}

class _RainPageState extends ConsumerState<RainPage> with OnMap {
  List<RainAt>? _all;
  AppFailure? _failure;
  String _from = '';

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    setState(() => _failure = null);
    final g = ref.read(guideProvider), mine = g != null && identical(g.way, widget.way);
    final points = rainPoints(
      widget.way,
      gone: mine ? g.now?.gone ?? 0 : 0,
      start: widget.start > 0 ? widget.start : Clock.unix,
    );
    try {
      final asked = <Point, Future<Forecast>>{};
      for (final x in points) {
        final of = weatherProvider(weatherAt(x.at));
        // Another page may still hold the failure of before.
        if (!asked.containsKey(weatherAt(x.at)) && ref.read(of).hasError) ref.invalidate(of);
        asked[weatherAt(x.at)] ??= ref.read(of.future);
      }
      final all = <Point, Forecast>{for (final e in asked.entries) e.key: await e.value};
      if (!mounted) return;
      setState(() {
        _from = all.values.first.from;
        _all = [
          for (final x in points)
            RainAt(at: x.at, metres: x.metres, when: x.when, hour: all[weatherAt(x.at)]!.at(x.when)),
        ];
      });
      redraw();
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  List<String> get overlays => const ['route', 'dots', 'lines'];

  @override
  void drawOnMap() {
    final p = context.yf, l = _all ?? const <RainAt>[];
    hands.put(
      'route',
      collection([
        lineOf(widget.way.line, {'c': hex(p.inkFaint)}),
      ]),
    );
    hands.put(
      'lines',
      collection([
        for (var i = 1; i < l.length; i++)
          if (l[i].wet || l[i - 1].wet)
            () {
              final m = widget.way.metres - l.last.metres;
              final (a, x) = widget.way.at(m + l[i - 1].metres);
              final (b, y) = widget.way.at(m + l[i].metres);
              return lineOf([a, ...widget.way.line.sublist(math.min(x, y), y), b], {'w': 7});
            }(),
      ]),
    );
    hands.put(
      'dots',
      collection([
        for (final x in l) pointAt(x.at, {if (!x.wet) 'c': hex(p.inkFaint), 'r': x.wet ? 8 : 5}),
      ]),
    );
    hands.fit(widget.way.line);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), l = _all;
    final most = (l ?? const []).fold(0.0, (s, x) => math.max(s, x.hour?.rain ?? 0));
    return MapPage(
      head: PageTop(w('Rain on the way')),
      children: [
        if (_failure case final f?)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
                YfQuietButton(label: w('Try again'), icon: Ph.arrowClockwise, onTap: _ask),
              ],
            ),
          )
        else if (l == null)
          Text(w('Asking for the weather'), style: YfType.body.copyWith(color: p.inkSoft))
        else ...[
          Text(rainWords(l, m.hour), style: YfType.heading.copyWith(color: p.ink)),
          YfCard(
            child: Column(
              spacing: 10,
              children: [
                for (final x in l)
                  Semantics(
                    label: [m.hour(x.when), if (x.hour == null) w('not known') else _say(x.hour!)].join(', '),
                    excludeSemantics: true,
                    child: Row(
                      spacing: 12,
                      children: [
                        SizedBox(
                          width: 58 * MediaQuery.textScalerOf(context).scale(10) / 10,
                          child: Text(m.hour(x.when), style: YfType.number.copyWith(color: p.ink)),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: Stack(
                              children: [
                                ColoredBox(
                                  color: p.raised,
                                  child: const SizedBox(height: 10, width: double.infinity),
                                ),
                                FractionallySizedBox(
                                  widthFactor: most <= 0 ? 0 : ((x.hour?.rain ?? 0) / math.max(most, 2)).clamp(0, 1),
                                  child: ColoredBox(color: p.accent, child: const SizedBox(height: 10)),
                                ),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 74 * MediaQuery.textScalerOf(context).scale(10) / 10,
                          child: Text(
                            x.hour == null
                                ? w('not known')
                                : x.wet
                                ? w('{n} mm', {'n': m.number(x.hour!.rain!, 1)})
                                : w('dry'),
                            textAlign: TextAlign.end,
                            style: YfType.caption.copyWith(color: x.wet ? p.accentText : p.inkSoft),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Text(
            w('Forecast of {name}, for each point at the time you are there.', {'name': _from}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }

  String _say(WeatherHour h) => h.wet ? w('{n} mm', {'n': ref.read(amountsProvider).number(h.rain!, 1)}) : w('dry');
}

/// The tool without a way: asks where to, and takes the best way by car, or the kind of travel of last time.
class RainAsk extends ConsumerWidget {
  const RainAsk({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PickFirst(
    title: w('Rain on the way to where?'),
    then: (s) => _RainTo(to: s),
  );
}

class _RainTo extends ConsumerStatefulWidget {
  const _RainTo({required this.to});
  final Spot to;
  @override
  ConsumerState<_RainTo> createState() => _RainToState();
}

class _RainToState extends ConsumerState<_RainTo> {
  late final Future<List<Way>> _way = _find();

  Future<List<Way>> _find() async {
    final at = ref.read(meProvider).at;
    if (at == null) throw AppFailure('no-start', w('yfgo does not know where you are.'));
    final by = switch (ref.read(settingsProvider.notifier).get(const Setting('way.travel', ''))) {
      'moto' => YfBy.motorbike,
      'bike' => YfBy.bike,
      'walk' => YfBy.walk,
      _ => YfBy.car,
    };
    return ref.read(wayFinderProvider).find(WayAsk(stops: [at, widget.to.at], by: by, most: 1), YfStop());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _way,
    builder: (context, s) => s.hasData
        ? RainPage(way: s.data!.first)
        : MapPage(
            head: PageTop(w('Rain on the way')),
            children: [
              Text(
                s.hasError ? AppFailure.of(s.error!).say : w('Looking for the way'),
                style: YfType.body.copyWith(color: context.yf.inkSoft),
              ),
            ],
          ),
  );
}
