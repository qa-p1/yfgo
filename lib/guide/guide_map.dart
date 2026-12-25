import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/log.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/me.dart';
import '../map/on_map.dart';
import '../world/ways.dart';
import 'guide_service.dart';

/// Moves the map with the drive and draws the way that is left. The camera is the engine's own and glides from one position to
/// the next in the second between them, so nothing is worked out here for each frame.
mixin GuideMap<T extends ConsumerStatefulWidget> on OnMap<T> {
  /// The map goes with you. A finger on the map stops it, and it comes back by itself.
  final ValueNotifier<bool> following = ValueNotifier(true);
  Timer? _back;
  int _version = -1;

  /// Where the map was sent last: place, zoom, bearing.
  (Point, double, double)? _at;
  double _from = -1;

  /// The way as it was drawn last: which one, and from how many metres on.
  (int, int)? _drawn;

  static const _near = 9000.0;

  @override
  List<String> get overlays => const ['route', 'lines', 'alts', 'pins', 'dots'];

  @override
  void initState() {
    super.initState();
    hands.byHand.addListener(_touched);
    unawaited(WakelockPlus.enable().catchError((Object e) => Log.warn('guide', e)));
  }

  @override
  void dispose() {
    _back?.cancel();
    hands.byHand.removeListener(_touched);
    drawMeElsewhere(false);
    following.dispose();
    unawaited(WakelockPlus.disable().catchError((Object e) => Log.warn('guide', e)));
    super.dispose();
  }

  void _touched() {
    if (!hands.byHand.value || !onTop) return;
    leave();
    _back = Timer(const Duration(seconds: 14), follow);
  }

  /// The map stands still, or shows the whole way.
  void leave() {
    _back?.cancel();
    following.value = false;
    _at = null;
    drawMeElsewhere(false);
  }

  void follow() {
    if (!mounted) return;
    _back?.cancel();
    following.value = true;
    drawMeElsewhere(true);
    hands.put('me', collection(const []));
    _move(ref.read(guideProvider), quick: false);
  }

  void whole() {
    final v = ref.read(guideProvider);
    if (v == null) return;
    leave();
    hands.fit([v.way.at(v.now?.gone ?? 0).$1, ...v.way.line.skip(v.way.at(v.now?.gone ?? 0).$2)]);
    _back = Timer(const Duration(seconds: 14), follow);
  }

  @override
  void drawOnMap() {
    _version = -1;
    _drawn = null;
    _at = null;
    hands.follow.value = Follow.off;
    if (following.value) {
      drawMeElsewhere(true);
      hands.put('me', collection(const []));
    }
    show(ref.read(guideProvider));
  }

  /// Called for each new view of the guidance.
  void show(GuideView? v) {
    if (v == null || !onTop) return;
    final gone = v.now?.gone ?? 0;
    if (_version != v.version || (gone - _from).abs() > _near * 0.6) {
      _version = v.version;
      _from = gone;
      // The far part is drawn once in a while, the near one each second.
      hands
        ..put('lines', collection([if (v.left > _near) _line(v.way, gone + _near, double.infinity, far: true)]))
        ..mark([
          for (final (i, s) in v.stopsLeft.indexed) Pin(s.at, icon: '${i + 1}', id: 'stop $i', spot: s),
          Pin(v.going.to.at, icon: 'flag', id: 'to', order: 9, spot: v.going.to),
          if (v.going.then case final t?) Pin(t.at, icon: t.kind, id: 'then', spot: t),
        ]);
    }
    if (_drawn != (v.version, gone.round())) {
      _drawn = (v.version, gone.round());
      hands.put('route', collection([_line(v.way, gone, _from + _near)]));
    }
    if (following.value) _move(v);
  }

  Map<String, Object?> _line(Way w, double from, double to, {bool far = false}) {
    final (a, i) = w.at(from);
    final (b, j) = w.at(math.min(to, w.along.last));
    return lineOf(
      [a, ...w.line.sublist(math.min(i, j), j), b],
      {
        if (far) 'w': 8,
        // Seen from low, dots in a line become splinters. The whole way keeps them.
        if (far && w.travel == Travel.walk) 'dash': 1,
      },
    );
  }

  /// In the last seconds before a turn the map moves as smoothly as on any page. On the stretches between, half the pictures
  /// look the same and cost half the battery.
  static int picturesOf(GuideView v) {
    final n = v.now;
    return n == null || n.turn.metres < math.max(60, n.speed * 1.7) ? 60 : 30;
  }

  static double zoomOf(GuideView v) {
    if (v.way.travel == Travel.walk) return 18.2;
    if (v.way.travel == Travel.bike) return 17.4;
    final speed = v.now?.speed ?? 0, near = (v.now?.turn.metres ?? 1000) < math.max(130, speed * 4);
    final z = speed < 30 ? 17.4 : (speed < 55 ? 16.9 : (speed < 85 ? 16.1 : 15.2));
    return near ? z + 0.5 : z;
  }

  double tiltOf(GuideView? v) => MediaQuery.disableAnimationsOf(context) ? 0 : (v?.way.travel == Travel.walk ? 48 : 56);

  void _move(GuideView? v, {bool quick = true}) {
    if (v == null) return;
    final n = v.now;
    final Point at = n == null ? v.way.line.first : (n.lon, n.lat);
    final double turn = n?.heading ?? (v.way.line.length > 1 ? bearingTo(v.way.line[0], v.way.line[1]) : 0.0);
    // At a red light nothing moves, so nothing is drawn.
    final to = (at, zoomOf(v), turn);
    if (quick && _at != null && metresBetween(_at!.$1, at) < 0.5 && _at!.$2 == to.$2 && (_at!.$3 - turn).abs() < 1)
      return;
    _at = to;
    hands.glide(
      at,
      zoom: zoomOf(v),
      bearing: turn,
      pitch: tiltOf(v),
      time: quick ? 1000 : 500,
      pictures: quick ? picturesOf(v) : null,
    );
  }
}
