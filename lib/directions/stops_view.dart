import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../search/search.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'trip.dart';
import 'way_on_map.dart';
import 'words.dart';

/// At most so many places on one trip.
const mostStops = 25;

/// A good order without streets, from straight lines: swaps and moves until none makes it shorter. The first place stays, and so
/// do all that are [fixed]. With [back] it ends where it began.
List<int> roughOrder(List<Point> l, List<bool> fixed, {bool back = false}) {
  final order = [for (var i = 0; i < l.length; i++) i];
  double far(int a, int b) => metresBetween(l[a], l[b]);
  double all(List<int> o) {
    var s = back ? far(o.last, o.first) : 0.0;
    for (var i = 1; i < o.length; i++) {
      s += far(o[i - 1], o[i]);
    }
    return s;
  }

  final free = [
    for (var i = 1; i < l.length; i++)
      if (!fixed[i]) i,
  ];
  var best = all(order), better = true;
  while (better) {
    better = false;
    for (final i in free) {
      for (final j in free) {
        if (i >= j) continue;
        // Swap two, or turn the part between them around when nothing in it is held.
        for (final turn in [false, true]) {
          if (turn && [for (var k = i; k <= j; k++) fixed[k]].contains(true)) continue;
          final o = [...order];
          if (turn) {
            o.setRange(i, j + 1, order.sublist(i, j + 1).reversed);
          } else {
            o[i] = order[j];
            o[j] = order[i];
          }
          final m = all(o);
          if (m < best - 1) {
            best = m;
            order.setAll(0, o);
            better = true;
          }
        }
      }
    }
  }
  return order;
}

/// The best order of up to 25 stops. Those that are held keep their place.
class StopsPage extends ConsumerStatefulWidget {
  const StopsPage({super.key, required this.trip});
  final TripKey trip;
  @override
  ConsumerState<StopsPage> createState() => _StopsPageState();
}

class _StopsPageState extends ConsumerState<StopsPage> with OnMap {
  final _latest = Latest();
  List<TripStop> _stops = [];
  bool _back = false, _busy = false;
  double? _now, _saved;
  Way? _way;
  AppFailure? _failure;

  TripNow get _trip => ref.read(tripProvider(widget.trip).notifier);

  @override
  void initState() {
    super.initState();
    final v = ref.read(tripProvider(widget.trip));
    _stops = [
      for (final s in v.stops)
        if (!s.silent) s,
      TripStop(v.to),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _count() : null);
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['route', 'alts', 'dots', 'pins'];

  @override
  void drawOnMap() {
    final way = _way;
    if (way == null) return;
    drawWays(hands, context.yf, way: way, stops: [for (final s in _stops) s.spot]);
    hands.fit(way.line);
  }

  YfBy get _by {
    final t = ref.read(tripProvider(widget.trip)).travel;
    return switch (t) {
      Travel.metro => YfBy.car,
      Travel.car => YfBy.car,
      Travel.moto => YfBy.motorbike,
      Travel.bike => YfBy.bike,
      Travel.walk => YfBy.walk,
    };
  }

  List<Point>? get _points {
    final start = _trip.start;
    return start == null ? null : [start, for (final s in _stops) s.spot.at];
  }

  /// The way through all in the order that is shown.
  Future<void> _count({double? saved}) async {
    final l = _points;
    if (l == null || l.length < 2) return;
    setState(() {
      _busy = true;
      _failure = null;
      _saved = saved;
    });
    try {
      final way = await _latest(
        (stop) => ref
            .read(wayFinderProvider)
            .find(WayAsk(stops: [...l, if (_back) l.first], by: _by, most: 1, avoid: _avoid), stop),
      );
      if (!mounted) return;
      setState(() {
        _way = way.first;
        _now = way.first.seconds;
        _busy = false;
      });
      redraw();
    } on AppFailure catch (e) {
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
      });
    }
  }

  Set<String> get _avoid => {...ref.read(settingsProvider.notifier).get(avoidSetting)};

  Future<void> _best() async {
    final l = _points;
    if (l == null || _stops.length < 2) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final before = _now;
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      final fixed = [true, for (final s in _stops) s.fixed];
      final order = await _latest((stop) async {
        try {
          if (roads != null) return await roads.order(stops: l, fixed: fixed, by: _by, back: _back, stop: stop);
        } on YfError catch (e) {
          if (e.code == 'stopped') rethrow;
        }
        // No streets are saved here. Straight lines give a good order too.
        return roughOrder(l, fixed, back: _back);
      });
      if (!mounted) return;
      final next = [for (final i in order.skip(1)) _stops[i - 1]];
      final same = [for (final (i, s) in next.indexed) identical(s, _stops[i])].every((x) => x);
      setState(() => _stops = next);
      await _count();
      final now = _now;
      if (mounted && !same && before != null && now != null && before - now > 45) setState(() => _saved = before - now);
    } on AppFailure catch (e) {
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
      });
    }
  }

  Future<void> _add() async {
    if (_stops.length >= mostStops) {
      showYfToast(context, w('{n} stops are the most.', {'n': mostStops}));
      return;
    }
    final s = await Search.pick(context, title: w('Add a stop'));
    if (s == null || !mounted) return;
    setState(() => _stops = [..._stops, TripStop(s)]);
    _count();
  }

  void _use() {
    final start = _trip.start;
    final all = [
      ..._stops,
      if (_back && start != null) TripStop(Spot(at: start, name: w('Where you started'), kind: 'place', source: 'you')),
    ];
    _trip.order(all);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(tripProvider(widget.trip).select((v) => v.travel));
    final p = context.yf, m = ref.watch(amountsProvider);
    final travel = ref.read(tripProvider(widget.trip)).travel;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('Stops')),
          Row(
            children: [
              Expanded(
                child: Text(
                  _now == null ? w('Counting') : m.time(_now!),
                  style: YfType.heading.copyWith(color: _busy ? p.inkSoft : p.ink),
                ),
              ),
              if (_saved case final s?) YfPill(w('{time} saved', {'time': m.time(s)}), accent: true),
            ],
          ),
        ],
      ),
      bottom: YfPrimaryButton(label: w('Use this order'), icon: Ph.check, onTap: _stops.isEmpty ? null : _use),
      children: [
        if (_failure case final f?)
          YfCard(
            child: Text(f.say, style: YfType.strong.copyWith(color: p.warn)),
          ),
        YfCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _stops.length,
            onReorderItem: (a, b) {
              setState(() {
                final l = [..._stops];
                final x = l.removeAt(a);
                _stops = l..insert(b, x);
              });
              _count();
            },
            itemBuilder: (context, i) {
              final s = _stops[i];
              return Row(
                key: ObjectKey(s),
                children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: Semantics(
                      label: w('Move {place}', {'place': s.spot.title}),
                      child: SizedBox.square(
                        dimension: YfSize.minTap,
                        child: Icon(Ph.dotsSixVertical, size: 20, color: p.inkSoft),
                      ),
                    ),
                  ),
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(YfRadii.pill)),
                    child: Text('${i + 1}', style: YfType.numberSmall.weight(680).copyWith(color: p.accentText)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      s.spot.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: YfType.strong.copyWith(color: p.ink),
                    ),
                  ),
                  YfIconButton(
                    icon: s.fixed ? PhFill.lockSimple : Ph.lockSimpleOpen,
                    iconColor: s.fixed ? p.accentText : p.inkSoft,
                    label: s.fixed
                        ? w('Let {place} move', {'place': s.spot.title})
                        : w('Hold {place} here', {'place': s.spot.title}),
                    onTap: () => setState(() => _stops = [..._stops]..[i] = TripStop(s.spot, fixed: !s.fixed)),
                  ),
                  YfIconButton(
                    icon: Ph.x,
                    label: w('Remove {place}', {'place': s.spot.title}),
                    onTap: _stops.length < 2
                        ? null
                        : () {
                            setState(() => _stops = [..._stops]..removeAt(i));
                            _count();
                          },
                  ),
                ],
              );
            },
          ),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: YfQuietButton(
                label: w('Find the best order'),
                icon: Ph.path,
                onPage: true,
                onTap: _busy || _stops.length < 2 ? null : _best,
              ),
            ),
            Expanded(
              child: YfQuietButton(label: w('Add a stop'), icon: Ph.plus, onPage: true, onTap: _add),
            ),
          ],
        ),
        YfCard(
          child: YfSwitchRow(
            icon: Ph.house,
            title: w('Come back here at the end'),
            value: _back,
            onChanged: (v) {
              setState(() => _back = v);
              _count();
            },
          ),
        ),
        YfSegmented<Travel>(
          values: const [Travel.car, Travel.moto, Travel.bike, Travel.walk],
          labels: [
            for (final t in const [Travel.car, Travel.moto, Travel.bike, Travel.walk]) travelName(t),
          ],
          value: travel == Travel.metro ? Travel.car : travel,
          onChanged: (t) {
            _trip.travel(t);
            WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _count() : null);
          },
        ),
      ],
    );
  }
}
