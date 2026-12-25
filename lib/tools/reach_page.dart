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
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import 'from_here.dart';

/// Colours every street that is reached in so many minutes.
class ReachPage extends ConsumerStatefulWidget {
  const ReachPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<ReachPage> createState() => _ReachPageState();
}

class _ReachPageState extends ConsumerState<ReachPage> with OnMap {
  late Spot _from = startOf(ref, widget.spot);
  final _run = Latest();
  YfBy _by = YfBy.walk;
  int _minutes = 15;
  bool _busy = true;
  List<YfReached> _streets = const [];
  double _metres = 0, _km2 = 0;
  AppFailure? _failure;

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
      final roads = await streetsAt(ref, _from.at);
      if (!mounted) return;
      final (streets, metres, edge) = await _run((stop) async {
        final r = await roads.reach(from: _from.at, by: _by, wish: YfWish.fast, seconds: _minutes * 60, stop: stop);
        return (await r.streets(), r.metres(), await r.edge(limit: _minutes * 60, steps: 90));
      });
      if (!mounted) return;
      setState(() {
        _streets = streets;
        _metres = metres;
        // The holes run the other way round and take their part away.
        _km2 = edge.fold(0.0, (a, l) => a + ringArea(pointsOf(l))).abs() / 1e6;
        _busy = false;
      });
      redraw();
      hands.fit([for (final l in edge) ...pointsOf(l)]);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
        _streets = const [];
      });
      redraw();
    }
  }

  @override
  void drawOnMap() {
    final whole = _minutes * 60;
    hands
      ..mark([Pin(_from.at, icon: 'flag')])
      ..put(
        'reach',
        collection([
          for (final s in _streets) lineOf(pointsOf(s.line), {'k': ((s.from + s.to) / 2 / whole).clamp(0, 1)}),
        ]),
      );
  }

  @override
  bool onMapTap(MapTap tap) {
    if (!tap.long) return false;
    _from = Spot(at: tap.at, source: 'you');
    _ask();
    return true;
  }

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
          PageTop(w('How far can I get?')),
          Text(
            _failure != null
                ? _failure!.say
                : _busy
                ? w('Looking at every street …')
                : w('{area}, {way} of streets', {'area': a.area(_km2 * 1e6), 'way': a.way(_metres)}),
            style: YfType.strong.copyWith(color: _busy || _failure != null ? p.inkSoft : p.ink),
          ),
        ],
      ),
      children: [
        YfChips<YfBy>(
          value: _by,
          choices: [
            YfChoice(YfBy.walk, w('On foot'), icon: Ph.personSimpleWalk),
            YfChoice(YfBy.bike, w('By bike'), icon: Ph.bicycle),
            YfChoice(YfBy.car, w('By car'), icon: Ph.car),
            YfChoice(YfBy.wheels, w('No stairs'), icon: Ph.wheelchair),
          ],
          onChanged: (x) => _put(() => _by = x),
        ),
        YfChips<int>(
          value: _minutes,
          choices: [
            for (final m in const [5, 10, 15, 20, 30]) YfChoice(m, w('{n} min', {'n': m})),
          ],
          onChanged: (x) => _put(() => _minutes = x),
        ),
        FromRow(spot: _from, onChanged: (s) => _put(() => _from = s)),
        Text(
          w('Green is near, red is the edge. Hold a point on the map to begin there.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        if (_failure != null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _ask),
      ],
    );
  }
}
