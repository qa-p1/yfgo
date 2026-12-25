import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../map/yf_map.dart' show speedSetting;
import '../map/looks/way_colours.dart';
import '../world/regions.dart';
import 'parts.dart';

/// From 9 km/h on it is a ride. On foot nobody wants a number.
const _rides = 2.5;

/// Your speed over the lower left of the map, with the limit of the street where its map is saved. It comes when you ride and goes
/// when you have stood for half a minute.
class SpeedNow extends ConsumerStatefulWidget {
  const SpeedNow({super.key});
  @override
  ConsumerState<SpeedNow> createState() => _SpeedNowState();
}

class _SpeedNowState extends ConsumerState<SpeedNow> {
  final _track = <YfFix>[];
  bool _on = false, _asking = false;
  int _limit = 0;
  Timer? _rest;
  late final MeNow _me = ref.read(meProvider.notifier);

  @override
  void dispose() {
    _rest?.cancel();
    if (_on) _me.done(this);
    super.dispose();
  }

  void _new(Here? h) {
    if (h == null || h.speed < 0 || h.off > 60) return;
    if (h.speed >= _rides) {
      _rest?.cancel();
      _rest = null;
      if (!_on) {
        _me.need(this, Need.move);
        setState(() => _on = true);
      }
      _street(h);
    } else if (_on && h.speed < 1) {
      _rest ??= Timer(const Duration(seconds: 30), () {
        _me.done(this);
        if (mounted) setState(() => _on = false);
        _rest = null;
        _track.clear();
        _limit = 0;
      });
    }
  }

  Future<void> _street(Here h) async {
    _track.add(YfFix(lon: h.at.$1, lat: h.at.$2, when: h.when, off: h.off, speed: h.speed, heading: h.heading));
    if (_track.length > 8) _track.removeAt(0);
    final roads = ref.read(engineProvider).value?.roads;
    if (roads == null || _asking || _track.length < 3) return;
    _asking = true;
    try {
      final on = (await roads.matched(track: [..._track], by: YfBy.car)).on_.lastOrNull;
      if (mounted && on != null && on.off < 25 && on.limit != _limit) setState(() => _limit = on.limit);
    } on Object catch (e) {
      Log.say('speed', '${e.runtimeType}'); // the number is right without a limit
    }
    _asking = false;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.here), (_, h) => _new(h));
    final show = _on && ref.watch(setting(speedSetting));
    if (!show) return const SizedBox.shrink();
    final p = context.yf, a = ref.watch(amountsProvider);
    final speed = ref.watch(meProvider.select((m) => m.here?.speed ?? 0)).clamp(0, 400).toDouble();
    final over = _limit > 0 && speed * 3.6 > _limit * 1.05 + 3;
    return FloatingCard(
      radius: 20,
      child: YfPress(
        onTap: () => context.push('/here'),
        radius: 20,
        color: over ? signRed : p.surface,
        label: [
          '${a.speed(speed)} ${a.speedWord}',
          if (_limit > 0) w('the limit is {n}', {'n': a.speed(_limit / 3.6)}),
          if (over) w('too fast'),
        ].join(', '),
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 6, _limit > 0 ? 7 : 14, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    a.speed(speed),
                    style: YfType.heading.copyWith(color: over ? signWhite : p.ink, fontSize: 24, height: 1.1),
                  ),
                  Text(a.speedWord, style: YfType.small.copyWith(color: over ? signWhite : p.inkSoft)),
                ],
              ),
              if (_limit > 0) LimitSign(a.speed(_limit / 3.6), size: 40),
            ],
          ),
        ),
      ),
    );
  }
}
