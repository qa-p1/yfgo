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
import '../core/yours.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/around.dart';
import 'from_here.dart';
import 'score_page.dart' show middleOf;

/// Shows only the streets that are within your time to work and close to what you want close.
class FlatPage extends ConsumerStatefulWidget {
  const FlatPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<FlatPage> createState() => _FlatPageState();
}

class _FlatPageState extends ConsumerState<FlatPage> with OnMap {
  late Spot _work =
      widget.spot ??
      ref.read(yourPlacesProvider).where((y) => y.role == 'work').firstOrNull?.spot ??
      startOf(ref, null);
  final _run = Latest();
  YfBy _by = YfBy.bike;
  int _minutes = 20;
  final Set<String> _near = {'park'};
  bool _busy = true;
  List<(List<Point>, double)> _good = const [];
  double _all = 0, _metres = 0;
  AppFailure? _failure;

  static const _wants = {
    'park': ('A park', Ph.tree, ['park', 'garden'], 600.0),
    'train': ('A metro or train', Ph.train, ['metro', 'train'], 900.0),
    'shop': ('A food shop', Ph.basket, ['supermarket', 'convenience', 'market'], 500.0),
    'school': ('A school', Ph.graduationCap, ['school', 'kindergarten'], 900.0),
    'cafe': ('Cafes', Ph.coffee, ['cafe'], 400.0),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _run.stop();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['reach', 'pins'];

  Future<void> _ask() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final at = _work.at, roads = await streetsAt(ref, at);
      if (!mounted) return;
      final (streets, edge) = await _run((stop) async {
        final r = await roads.reach(from: at, by: _by, wish: YfWish.fast, seconds: _minutes * 60, stop: stop);
        return (await r.streets(), await r.edge(limit: _minutes * 60, steps: 60));
      });
      final far = edge.expand(pointsOf).fold(0.0, (d, p) => metresBetween(at, p) > d ? metresBetween(at, p) : d);
      final wants = <(double, Set<(int, int)>)>[];
      for (final k in _near) {
        final (_, _, kinds, within) = _wants[k]!;
        if (!mounted) return;
        final l = await placesAt(ref, at, kinds: kinds, within: far + within, most: 1500);
        // A net of 200 m tells at once whether something is close.
        final net = <(int, int)>{};
        for (final n in l) {
          final (x, y) = _cell((n.place.lon, n.place.lat));
          final r = (within / 200).floor();
          for (var i = -r; i <= r; i++) {
            for (var j = -r; j <= r; j++) {
              if (i * i + j * j <= r * r) net.add((x + i, y + j));
            }
          }
        }
        wants.add((within, net));
      }
      if (!mounted) return;
      // Nobody lives on a main road by choice, and it is loud there.
      final good = <(List<Point>, double)>[];
      var all = 0.0, some = 0.0;
      for (final s in streets) {
        final l = pointsOf(s.line);
        if (l.length < 2) continue;
        final m = metresBetween(l.first, l.last);
        all += m;
        final c = _cell(middleOf(l));
        if (!wants.every((x) => x.$2.contains(c))) continue;
        some += m;
        good.add((l, ((s.from + s.to) / 2 / (_minutes * 60)).clamp(0, 1).toDouble()));
      }
      setState(() {
        _good = good;
        _all = all;
        _metres = some;
        _busy = false;
      });
      redraw();
      hands.fit([at, for (final g in good) g.$1.first]);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
      });
    }
  }

  static (int, int) _cell(Point p) => ((p.$1 * 550).floor(), (p.$2 * 550).floor());

  @override
  void drawOnMap() => hands
    ..mark([Pin(_work.at, icon: 'office')])
    ..put(
      'reach',
      collection([
        for (final (l, k) in _good) lineOf(l, {'k': k}),
      ]),
    );

  void _put(VoidCallback change) {
    setState(change);
    _ask();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Where could I live?')),
          Text(
            _failure != null
                ? _failure!.say
                : _busy
                ? w('Looking at every street …')
                : _good.isEmpty
                ? w('No street has all of it. Take one wish away, or more time.')
                : w('{way} of streets fit, {n}% of all in reach', {
                    'way': a.way(_metres),
                    'n': (_metres / (_all == 0 ? 1 : _all) * 100).round(),
                  }),
            style: YfType.strong.copyWith(color: _busy || _failure != null ? p.inkSoft : p.ink),
          ),
        ],
      ),
      children: [
        FromRow(
          spot: _work,
          title: w('Your work or school. Tap to change it.'),
          onChanged: (s) => _put(() => _work = s),
        ),
        YfSection(w('How long may the way be?')),
        YfChips<YfBy>(
          value: _by,
          choices: [
            YfChoice(YfBy.walk, w('On foot'), icon: Ph.personSimpleWalk),
            YfChoice(YfBy.bike, w('By bike'), icon: Ph.bicycle),
            YfChoice(YfBy.car, w('By car'), icon: Ph.car),
          ],
          onChanged: (x) => _put(() => _by = x),
        ),
        YfChips<int>(
          value: _minutes,
          choices: [
            for (final m in const [10, 15, 20, 30]) YfChoice(m, w('{n} min', {'n': m})),
          ],
          onChanged: (x) => _put(() => _minutes = x),
        ),
        YfSection(w('What should be close?')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final MapEntry(:key, value: (title, icon, _, _)) in _wants.entries)
              YfPress(
                onTap: () => _put(() => _near.contains(key) ? _near.remove(key) : _near.add(key)),
                radius: YfRadii.chip,
                selected: _near.contains(key),
                color: _near.contains(key) ? p.accent : p.surface,
                child: SizedBox(
                  height: YfSize.minTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Icon(icon, size: 18, color: _near.contains(key) ? p.onAccent : p.ink),
                        Text(
                          w(title),
                          style: YfType.strong.copyWith(color: _near.contains(key) ? p.onAccent : p.ink, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
