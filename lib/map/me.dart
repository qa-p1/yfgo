import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/location.dart';
import '../core/sheet/covered.dart';
import 'geo.dart';
import 'hands.dart';
import 'steady.dart';

/// Draws where you are, and moves the map with you when it follows.
class MeOnMap extends ConsumerStatefulWidget {
  const MeOnMap({super.key, required this.hands});
  final MapHands hands;
  @override
  ConsumerState<MeOnMap> createState() => _MeOnMapState();
}

class _MeOnMapState extends ConsumerState<MeOnMap> with SingleTickerProviderStateMixin {
  late final AnimationController _go = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..addListener(_draw);
  Point? _from, _to;
  double _bearing = 0;
  (Point, double, double)? _drawn;
  final _steady = Steady();

  /// Guidance draws the sign itself, on the way.
  static bool byOther = false;

  @override
  void initState() {
    super.initState();
    widget.hands.follow.addListener(_follow);
    Covered.rest.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _new(null, ref.read(meProvider)) : null);
  }

  @override
  void dispose() {
    widget.hands.follow.removeListener(_follow);
    Covered.rest.removeListener(_follow);
    _go.dispose();
    super.dispose();
  }

  Point? get _now {
    final a = _from, b = _to;
    if (a == null || b == null) return b;
    final t = Curves.linear.transform(_go.value);
    return (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
  }

  void _new(Me? old, Me me) {
    final at = me.at;
    if (at == null || byOther) return;
    final moved = _to == null || metresBetween(_to!, at) > 0.5;
    if (moved) {
      final far = _to == null || metresBetween(_to!, at) > 400 || MediaQuery.disableAnimationsOf(context);
      _from = far ? at : _now;
      _to = at;
      // Only while it moves is anything drawn.
      far ? _go.value = 1 : _go.forward(from: 0);
    }
    _draw();
    if (widget.hands.follow.value != Follow.off) _follow();
  }

  void _draw() {
    final p = _now, me = ref.read(meProvider);
    if (byOther) _drawn = null;
    if (p == null || byOther) return;
    final turn = me.compass >= 0 ? me.compass : (me.here?.heading ?? -1);
    final off = me.here?.off ?? 0;
    if (turn >= 0) _bearing = _steady.take(turn, moving: (me.here?.speed ?? 0) > 1);
    // The compass speaks many times a second, also when nothing turns.
    if (_drawn == (p, _bearing, off)) return;
    _drawn = (p, _bearing, off);
    widget.hands.put(
      'me',
      collection([
        pointAt(p, {'d': _bearing, if (off > 25) 'off': off}),
      ]),
    );
  }

  void _follow() {
    final p = ref.read(meProvider).at, h = widget.hands;
    if (p == null) return;
    final zoom = (h.cam.value?.zoom ?? 16) < 14 ? 16.0 : null;
    switch (h.follow.value) {
      case Follow.off:
        return;
      case Follow.centre:
        h.glide(p, zoom: zoom, bearing: 0, pitch: 0, time: 500);
      case Follow.turn:
        h.glide(p, zoom: zoom, bearing: _bearing, pitch: 0, time: 400);
      case Follow.tilt:
        h.glide(p, zoom: zoom ?? 17.5, bearing: _bearing, pitch: 58, time: 400);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider, _new);
    return const SizedBox.shrink();
  }
}

/// Set by guidance while it draws the sign itself.
void drawMeElsewhere(bool on) => _MeOnMapState.byOther = on;
