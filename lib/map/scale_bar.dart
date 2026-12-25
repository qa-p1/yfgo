import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import 'hands.dart';

/// Metres of one dot of the screen: a tile of 512 dots holds the world at zoom 0.
double metresOfDot(double lat, double zoom) => 40075016.686 * math.cos(lat * math.pi / 180) / (512 * math.pow(2, zoom));

/// The longest round length (1, 2 or 5 and noughts) of [unit] that is at most [most] metres, in metres.
double roundLength(double most, {double unit = 1}) {
  if (!(most > 0) || !most.isFinite) return 0;
  final x = most / unit, p = math.pow(10, (math.log(x) / math.ln10).floor()).toDouble();
  return [5.0, 2.0, 1.0].map((k) => k * p).firstWhere((k) => k <= x * 1.0000001, orElse: () => p) * unit;
}

/// How long the ground is, for as long as the zoom changes and a moment after.
class ScaleBar extends ConsumerStatefulWidget {
  const ScaleBar({super.key, required this.hands});
  final MapHands hands;
  @override
  ConsumerState<ScaleBar> createState() => _ScaleBarState();
}

class _ScaleBarState extends ConsumerState<ScaleBar> {
  Timer? _gone;
  double? _zoom;
  Cam? _cam;

  @override
  void initState() {
    super.initState();
    widget.hands.cam.addListener(_moved);
    _zoom = widget.hands.cam.value?.zoom;
  }

  @override
  void didUpdateWidget(ScaleBar old) {
    super.didUpdateWidget(old);
    if (old.hands == widget.hands) return;
    old.hands.cam.removeListener(_moved);
    widget.hands.cam.addListener(_moved);
  }

  @override
  void dispose() {
    widget.hands.cam.removeListener(_moved);
    _gone?.cancel();
    super.dispose();
  }

  void _moved() {
    final c = widget.hands.cam.value;
    if (c == null || !mounted) return;
    // A small change is a hand that shakes.
    if (_zoom != null && (c.zoom - _zoom!).abs() < 0.02 && _gone == null) return;
    _zoom = c.zoom;
    setState(() => _cam = c);
    _gone?.cancel();
    _gone = Timer(const Duration(milliseconds: 1600), () {
      _gone = null;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    if (c == null) return const SizedBox.shrink();
    final a = ref.watch(amountsProvider), p = context.yf, per = metresOfDot(c.at.$2, c.zoom);
    // Round in the unit that is said: feet and miles are other lengths than metres.
    final most = per * 96, unit = !a.miles ? 1.0 : (most < 400 ? 0.3048 : 1609.344);
    final long = roundLength(most, unit: unit), wide = long / per;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _gone == null ? 0 : 1,
        duration: YfMotion.quick,
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                a.way(long),
                style: YfType.small.copyWith(
                  color: p.ink,
                  shadows: [
                    for (final o in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)])
                      Shadow(color: p.surface, offset: o, blurRadius: 2),
                  ],
                ),
              ),
              CustomPaint(size: Size(wide, 7), painter: _Bar(p.ink, p.surface)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bar extends CustomPainter {
  const _Bar(this.ink, this.halo);
  final Color ink, halo;

  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..moveTo(1, 0)
      ..lineTo(1, s.height - 1)
      ..lineTo(s.width - 1, s.height - 1)
      ..lineTo(s.width - 1, 0);
    for (final (c, wide) in [(halo, 5.0), (ink, 2.0)]) {
      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = wide,
      );
    }
  }

  @override
  bool shouldRepaint(_Bar old) => old.ink != ink || old.halo != halo;
}
