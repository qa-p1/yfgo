import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../world/look_at.dart';

/// "What is that over there?": point the phone, and it says which house, tower, hill or street you look at.
class PointPage extends ConsumerStatefulWidget {
  const PointPage({super.key});
  @override
  ConsumerState<PointPage> createState() => _PointPageState();
}

class _PointPageState extends ConsumerState<PointPage> {
  late final MapHands map = ref.read(mapProvider);
  late final MeNow _me = ref.read(meProvider.notifier);
  double _way = 0;
  bool _busy = false;
  List<Looked>? _seen;
  Object? _bad;
  Timer? _still;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
    final me = ref.read(meProvider);
    _way = me.compass >= 0 ? me.compass : map.cam.value?.bearing ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (me.at != null) map.fly(me.at!, zoom: 16.4);
      _draw();
      _ask();
    });
  }

  @override
  void dispose() {
    _still?.cancel();
    map.wipe(['lines']);
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  void _turn(double to) {
    if (turned(_way, to).abs() < 2) return;
    setState(() => _way = to % 360);
    _draw();
    _still?.cancel();
    _still = Timer(const Duration(milliseconds: 500), _ask);
  }

  void _draw() {
    final at = ref.read(meProvider).at;
    if (at != null) map.line('lines', [at, goFrom(at, _way, 3000)], width: 4);
  }

  Future<void> _ask() async {
    final at = ref.read(meProvider).at, run = ++_run;
    if (at == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final l = await lookAlong(ref, at, _way);
      if (!mounted || run != _run) return;
      setState(() {
        _seen = l;
        _bad = null;
        _busy = false;
      });
      final first = l.where((x) => x.metres > 0).firstOrNull;
      if (first != null) {
        map.put(
          'dots',
          collection([
            pointAt(first.spot.at, {'id': 'd0', 'kind': first.spot.kind}),
          ]),
        );
      }
    } on Object catch (e, s) {
      Log.warn('point', e, s);
      if (mounted && run == _run) {
        setState(() {
          _bad = e;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider);
    ref.listen(meProvider.select((m) => m.compass), (_, c) => c >= 0 ? _turn(c) : null);
    final l = _seen, first = l?.firstOrNull;
    String name(Looked x) => x.spot.name.isEmpty ? w('A house without a name') : x.spot.name;
    String about(Looked x) => [
      if (x.metres > 0) a.way(x.metres) else w('You stand on it'),
      if (x.high > 0) w('{h} high', {'h': a.height(x.high)}),
    ].join(', ');
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('What is that over there?')),
          if (me.at != null)
            Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    first != null ? name(first) : (_busy ? w('Looking') : w('Nothing with a name there')),
                    style: YfType.display.copyWith(color: p.ink),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [
                      large(w('to the {where}', {'where': wind(_way)})),
                      if (first != null) about(first),
                    ].join(', '),
                    style: YfType.body.copyWith(color: p.inkSoft),
                  ),
                ],
              ),
            ),
        ],
      ),
      children: [
        if (me.at == null)
          CalmCard(
            w('yfgo has to know where you are for this.'),
            icon: Ph.gpsSlash,
            action: w('Use my location'),
            onAction: () async {
              await _me.ask();
              if (mounted) unawaited(_ask());
            },
          )
        else ...[
          if (me.compass < 0)
            YfCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Text(
                    w('This device has no compass. Turn the line on the map to where you look.'),
                    style: YfType.body.copyWith(color: p.inkSoft),
                  ),
                  Slider(value: _way, max: 360, divisions: 120, semanticFormatterCallback: wind, onChanged: _turn),
                ],
              ),
            ),
          if (_bad != null)
            CalmCard(AppFailure.of(_bad!).say, icon: Ph.warningCircle, action: w('Again'), onAction: _ask),
          if (l != null && l.length > 1)
            RowsCard([
              for (final x in l.skip(1).take(8))
                PlaceRow(
                  x.spot,
                  title: name(x),
                  metres: x.metres,
                  onTap: () => context.push('/place', extra: x.spot),
                ),
            ]),
          if (first != null)
            YfQuietButton(
              label: w('Show this place'),
              icon: Ph.mapPin,
              onPage: true,
              onTap: () => context.push('/place', extra: first.spot),
            ),
        ],
      ],
    );
  }
}
