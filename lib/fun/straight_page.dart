import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import '../world/ways.dart';

/// The longest straight line that can be walked from here.
class StraightPage extends ConsumerStatefulWidget {
  const StraightPage({super.key});
  @override
  ConsumerState<StraightPage> createState() => _StraightPageState();
}

class _StraightPageState extends ConsumerState<StraightPage> with OnMap {
  late Point _at = ref.read(meProvider).at ?? hands.middle;
  final _run = Latest();
  Way? _way;
  bool _busy = true;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _find() : null);
  }

  @override
  void dispose() {
    _run.stop();
    super.dispose();
  }

  Future<void> _find() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final roads = await streetsAt(ref, _at);
      final way = await _run((stop) async => Way(await roads.straight(from: _at, most: 12000, stop: stop)));
      if (!mounted) return;
      setState(() {
        _way = way;
        _busy = false;
      });
      redraw();
      unawaited(hands.fit(way.line));
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!mounted || e.stopped) return;
      setState(() {
        _failure = e;
        _way = null;
        _busy = false;
      });
      redraw();
    }
  }

  @override
  List<String> get overlays => const ['route'];
  @override
  void drawOnMap() => hands.put('route', collection([if (_way case final x?) lineOf(x.line)]));

  @override
  bool onMapTap(MapTap tap) {
    _at = tap.at;
    _find();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), x = _way;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Longest straight walk')),
          Text(
            _busy
                ? w('Looking in all directions …')
                : x == null
                ? ''
                : w('{way} to the {wind}, without a turn', {
                    'way': a.way(x.metres),
                    'wind': wind(bearingTo(x.line.first, x.line.last)),
                  }),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Walk it'),
        icon: PhFill.navigationArrow,
        busy: _busy,
        onTap: x == null || _busy
            ? null
            : () => context.push(
                '/guide',
                extra: Going(
                  way: x,
                  to: Spot(at: x.line.last, name: w('The end of the line'), source: 'you'),
                ),
              ),
      ),
      children: [
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.warning, action: w('Try again'), onAction: _find),
        Text(
          w('Tap the map to begin somewhere else. The line may bend a little, as streets do.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
