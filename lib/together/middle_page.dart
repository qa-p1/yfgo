import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import '../world/around.dart';

/// One who comes: from where and how.
class Comer {
  const Comer(this.spot, this.by);
  final Spot spot;
  final YfBy by;
}

/// How fair a place is: nobody has it much longer than the others, and all together not long. Smaller is better, seconds. Null
/// when somebody does not get there.
double? unfair(List<double> times) {
  if (times.isEmpty || times.any((t) => t < 0)) return null;
  final most = times.reduce(math.max), sum = times.fold(0.0, (a, b) => a + b);
  return most + sum / times.length * 0.5;
}

/// The point from which the others are not far: moved step by step to where the sum of the ways is least.
Point middleOf(List<Point> l) {
  var x = l.fold(0.0, (a, p) => a + p.$1) / l.length, y = l.fold(0.0, (a, p) => a + p.$2) / l.length;
  for (var i = 0; i < 40; i++) {
    var sum = 0.0, nx = 0.0, ny = 0.0;
    for (final p in l) {
      final k = 1 / math.max(1, metresBetween((x, y), p));
      sum += k;
      nx += p.$1 * k;
      ny += p.$2 * k;
    }
    (x, y) = (nx / sum, ny / sum);
  }
  return (x, y);
}

/// "Meet in the middle": the fairest place for everybody by real travel time.
class MiddlePage extends ConsumerStatefulWidget {
  const MiddlePage({super.key});
  @override
  ConsumerState<MiddlePage> createState() => _MiddlePageState();
}

typedef _Fair = ({Spot spot, List<double> times});

class _MiddlePageState extends ConsumerState<MiddlePage> with OnMap {
  final _all = <Comer>[];
  final _run = Latest();
  String _what = 'cafe';
  List<_Fair>? _found;
  AppFailure? _failure;
  bool _busy = false;

  static const _kinds = {
    'cafe': ('Coffee', Ph.coffee, ['cafe', 'tea']),
    'food': ('Food', Ph.forkKnife, ['restaurant', 'fast_food']),
    'park': ('A park', Ph.tree, ['park', 'garden']),
    'metro': ('A station', Ph.train, ['metro', 'train']),
    'mall': ('Shops', Ph.shoppingBag, ['mall', 'market', 'cinema']),
  };

  @override
  void initState() {
    super.initState();
    final me = ref.read(meProvider).at;
    if (me != null) _all.add(Comer(Spot(at: me, name: w('You'), source: 'you'), YfBy.car));
  }

  @override
  void dispose() {
    _run.stop();
    super.dispose();
  }

  @override
  void drawOnMap() {
    showSpots(
      hands,
      [for (final f in _found ?? const <_Fair>[]) f.spot],
      pins: 5,
      also: [
        for (final (i, c) in _all.indexed) Pin(c.spot.at, icon: 'home', text: c.spot.title, id: 'c$i', order: 200),
      ],
    );
    final l = [for (final c in _all) c.spot.at, for (final f in (_found ?? const <_Fair>[]).take(3)) f.spot.at];
    if (l.isNotEmpty) hands.fit(l, most: 15);
  }

  Future<void> _count() async {
    if (_all.length < 2) {
      setState(() => _found = null);
      return redraw();
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final from = [..._all], middle = middleOf([for (final c in from) c.spot.at]);
      final far = from.map((c) => metresBetween(c.spot.at, middle)).reduce(math.max);
      if (far > 60000) throw AppFailure('far', w('You are too far apart for this. It works within one region.'));
      final near = await placesAt(
        ref,
        middle,
        kinds: _kinds[_what]!.$3,
        within: math.max(1500, far * 0.6),
        most: 220,
        whole: false,
      );
      if (!mounted) return;
      final some = near.where((n) => n.place.name.isNotEmpty).toList();
      if (some.isEmpty) throw AppFailure('none', w('Nothing like it is known in the middle.'));
      final times = <List<double>>[];
      for (final c in from) {
        final roads = await streetsAt(ref, c.spot.at);
        if (!mounted) return;
        times.add(
          await _run((stop) async {
            // As far as the furthest place, with some room, at the speed of this one.
            final limit = metresBetween(c.spot.at, middle) * 2.4 / _speed(c.by) + 1500;
            final r = await roads.reach(from: c.spot.at, by: c.by, wish: YfWish.fast, seconds: limit, stop: stop);
            return r
                .at(
                  places: [
                    for (final n in some) ...[n.place.lon, n.place.lat],
                  ],
                )
                .toList();
          }),
        );
      }
      if (!mounted) return;
      final l = <(double, _Fair)>[];
      for (final (i, n) in some.indexed) {
        final t = [for (final x in times) x[i]], k = unfair(t);
        // Of two that are the same for everybody the better known one.
        if (k != null) l.add((k * (1 - n.place.known * 0.08), (spot: Spot.of(n.place), times: t)));
      }
      if (l.isEmpty) throw AppFailure('none', w('No place is reached by all of you. Try another kind.'));
      l.sort((a, b) => a.$1.compareTo(b.$1));
      setState(() {
        _found = [for (final (_, f) in l.take(10)) f];
        _busy = false;
      });
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
        _found = null;
      });
    }
  }

  static double _speed(YfBy by) => switch (by) {
    YfBy.walk => 1.25,
    YfBy.bike => 4,
    _ => 8,
  };

  Future<void> _add() async {
    final s = await Search.pick(context, title: w('Where does the next one start?'));
    if (s == null || !mounted) return;
    setState(() => _all.add(Comer(s, YfBy.car)));
    redraw();
    await _count();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), l = _found;
    IconData by(YfBy x) => switch (x) {
      YfBy.walk => Ph.personSimpleWalk,
      YfBy.bike => Ph.bicycle,
      _ => Ph.car,
    };
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Meet in the middle')),
          Text(w('Everybody has about the same time on the way.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        YfCard.rows([
          for (final (i, c) in _all.indexed)
            YfRow(
              icon: Ph.user,
              title: c.spot.title,
              detail: w('Tap the sign to change how they come'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  YfIconButton(
                    icon: by(c.by),
                    label: w('How they come'),
                    onTap: () {
                      final next = switch (c.by) {
                        YfBy.car => YfBy.bike,
                        YfBy.bike => YfBy.walk,
                        _ => YfBy.car,
                      };
                      setState(() => _all[i] = Comer(c.spot, next));
                      _count();
                    },
                  ),
                  YfIconButton(
                    icon: Ph.x,
                    label: w('Take away'),
                    onTap: () {
                      setState(() => _all.removeAt(i));
                      _count();
                    },
                  ),
                ],
              ),
            ),
          if (_all.length < 6)
            YfRow(
              icon: Ph.plus,
              title: _all.isEmpty ? w('Who comes from where?') : w('Add somebody'),
              trailing: const SizedBox.shrink(),
              onTap: _add,
            ),
        ]),
        YfChips<String>(
          scroll: true,
          value: _what,
          choices: [for (final MapEntry(:key, :value) in _kinds.entries) YfChoice(key, w(value.$1), icon: value.$2)],
          onChanged: (x) {
            setState(() => _what = x);
            _count();
          },
        ),
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.mapPin, action: w('Try again'), onAction: _count)
        else if (_busy)
          const RowsComing(rows: 4)
        else if (l != null)
          RowsCard([
            for (final f in l)
              PlaceRow(
                f.spot,
                more: [for (final t in f.times) a.time(t)].join(' / '),
                trailing: YfIconButton(
                  icon: Ph.usersThree,
                  label: w('Meet here'),
                  onTap: () => context.push('/meet', extra: f.spot),
                ),
                onTap: () => context.push('/place', extra: f.spot),
              ),
          ])
        else if (_all.length < 2)
          Text(w('Add at least two, with where each one starts.'), style: YfType.body.copyWith(color: p.inkSoft)),
      ],
    );
  }
}
