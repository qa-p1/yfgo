import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/leave.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'guide_service.dart';
import 'look.dart';
import 'parts.dart';

/// Arrows on the street in front of you, through the camera: for the first metres out of a station.
class CameraPage extends ConsumerStatefulWidget {
  const CameraPage({super.key});
  @override
  ConsumerState<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends ConsumerState<CameraPage> {
  CameraController? _camera;
  StreamSubscription<CompassEvent>? _compass;
  StreamSubscription<AccelerometerEvent>? _tilt;
  final _look = ValueNotifier<Look?>(null);
  double? _heading, _off;
  (double, double, double)? _up;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
    _compass = FlutterCompass.events?.listen((e) {
      final h = e.headingForCameraMode ?? e.heading;
      if (h == null) return;
      final old = _heading;
      final d = old == null ? 0.0 : (h - old + 540) % 360 - 180;
      _heading = old == null ? h : (old + d * (d.abs() > 25 ? 0.6 : 0.18) + 360) % 360;
      _off = e.accuracy;
      _show();
    }, onError: (Object e) => Log.warn('camera', e));
    _tilt = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
      final o = _up;
      _up = o == null
          ? (e.x, e.y, e.z)
          : (o.$1 + (e.x - o.$1) * 0.2, o.$2 + (e.y - o.$2) * 0.2, o.$3 + (e.z - o.$3) * 0.2);
      _show();
    }, onError: (Object e) => Log.warn('camera', e));
  }

  void _show() {
    final h = _heading, u = _up;
    if (h != null && u != null) _look.value = Look(heading: h, up: u);
  }

  Future<void> _open() async {
    try {
      final all = await availableCameras();
      final back = all.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? all.first;
      final c = CameraController(back, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      if (!mounted) return unawaited(c.dispose());
      setState(() => _camera = c);
    } on Object catch (e) {
      Log.warn('camera', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _compass?.cancel();
    _tilt?.cancel();
    _camera?.dispose();
    _look.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(guideProvider), me = ref.watch(meProvider), c = _camera, p = context.yf;
    final safe = MediaQuery.paddingOf(context);
    final ready = c != null && c.value.isInitialized;
    if (_failed || v == null || v.arrived) {
      return MapPage(
        head: PageTop(w('Through the camera')),
        children: [
          Text(
            _failed
                ? w('The camera does not start. Is it allowed, and does no other app use it?')
                : w('Start a walk first. Then the arrows lie on the street.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      );
    }
    return ColoredBox(
      color: p.raised,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: c.value.previewSize?.height ?? 720,
                height: c.value.previewSize?.width ?? 1280,
                child: CameraPreview(c),
              ),
            ),
          if (me.at case final at?)
            ValueListenableBuilder(
              valueListenable: _look,
              builder: (context, look, _) => look == null
                  ? const SizedBox.shrink()
                  : CustomPaint(
                      painter: StreetPainter(
                        look: MediaQuery.orientationOf(context) == Orientation.landscape ? look.sideways() : look,
                        // On the line, so that the arrows do not jump from one side of the street to the other.
                        me: v.now == null || v.now!.offWay ? at : v.way.at(v.now!.gone).$1,
                        arrows: arrowsAhead(v.way, v.now?.gone ?? 0),
                        accent: p.accent,
                        edge: p.onAccent,
                      ),
                    ),
            ),
          Positioned(
            left: 12 + safe.left,
            right: 12 + safe.right,
            top: safe.top + 10,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Expanded(
                  child: TurnCard(view: v, onTap: ref.read(guideProvider.notifier).sayAgain),
                ),
                YfPress(
                  onTap: () => leave(context),
                  label: w('Close'),
                  radius: 20,
                  color: p.surface,
                  child: SizedBox.square(dimension: 52, child: Icon(Ph.x, color: p.ink)),
                ),
              ],
            ),
          ),
          Positioned(
            left: 16 + safe.left,
            right: 16 + safe.right,
            bottom: safe.bottom + 16,
            child: Center(
              child: NotePill(
                icon: (me.here?.off ?? 0) > 25 ? Ph.gpsSlash : Ph.eye,
                text: (me.here?.off ?? 0) > 25
                    ? w('Your place is not exact yet. Go a few steps.')
                    : (_off ?? 0) > 30
                    ? w('Move the phone like an eight, the compass is not sure.')
                    : w('Look where you walk, not only at the screen.'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StreetPainter extends CustomPainter {
  const StreetPainter({
    required this.look,
    required this.me,
    required this.arrows,
    required this.accent,
    required this.edge,
  });
  final Look look;
  final Point me;
  final List<(Point, Point, Point)> arrows;
  final Color accent, edge;

  @override
  void paint(Canvas canvas, Size size) {
    // The far ones first, so near ones lie over them.
    for (final (i, a) in arrows.indexed.toList().reversed) {
      final l = look.project(me, a.$1, size), t = look.project(me, a.$2, size), r = look.project(me, a.$3, size);
      if (l == null || t == null || r == null) continue;
      final wide = (r - l).distance;
      if (wide < 3 || wide > size.width * 2) continue;
      final pale = (1 - i / arrows.length * 0.65).clamp(0.2, 1.0);
      final path = Path()
        ..moveTo(l.dx, l.dy)
        ..lineTo(t.dx, t.dy)
        ..lineTo(r.dx, r.dy);
      Paint line(Color c, double k) => Paint()
        ..color = c.withValues(alpha: pale)
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..strokeWidth = (wide * k).clamp(2, 60);
      canvas
        ..drawPath(path, line(edge, 0.30))
        ..drawPath(path, line(accent, 0.20));
    }
  }

  @override
  bool shouldRepaint(StreetPainter old) => old.look != look || old.me != me;
}
