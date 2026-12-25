import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/covered.dart';
import '../core/words/words.dart';
import 'chrome.dart' show FloatingCard;
import 'hands.dart';
import 'yf_map.dart';

/// Where an arrow at the edge of the free part of the map stands for a point outside of it, and where it points. Null when the
/// point is seen. [turn]: radians from up, to the right.
({Offset at, double turn})? edgeArrow(Rect free, Offset target, {double inset = 30}) {
  if (free.contains(target) || free.width < 2 * inset || free.height < 2 * inset) return null;
  final m = free.center, d = target - m;
  if (d.distance < 1) return null;
  final x = (free.width / 2 - inset) / d.dx.abs().clamp(1e-6, double.infinity);
  final y = (free.height / 2 - inset) / d.dy.abs().clamp(1e-6, double.infinity);
  return (at: m + d * math.min(x, y), turn: math.atan2(d.dx, -d.dy));
}

/// Where a point is on the screen, also far outside of what the engine can say: by its direction on the map.
Offset? screenOf(MapHands h, Point p, Offset middle) {
  final cam = h.cam.value;
  if (cam == null) return null;
  final per = 512 * math.pow(2, cam.zoom) / 360, la = cam.at.$2 * math.pi / 180;
  var dx = p.$1 - cam.at.$1;
  if (dx > 180) dx -= 360;
  if (dx < -180) dx += 360;
  double y(double lat) => math.log(math.tan(math.pi / 4 + lat.clamp(-85, 85) * math.pi / 360)) * 180 / math.pi;
  final e = dx * per, n = (y(p.$2) - y(cam.at.$2)) * per, t = cam.bearing * math.pi / 180;
  final flat = Offset(e * math.cos(t) - n * math.sin(t), -(e * math.sin(t) + n * math.cos(t)));
  assert(la.isFinite, 'a place on earth');
  return middle + flat;
}

/// Small arrows at the edge that point to you and to your target when the map was pulled away.
class LostArrows extends ConsumerWidget {
  const LostArrows({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(mapProvider), me = ref.watch(meProvider.select((m) => m.at)), p = context.yf;
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([h.cam, Covered.now, h.goal]),
      builder: (context, _) {
        final c = Covered.now.value;
        final free = Rect.fromLTRB(c.left, c.top + safe.top, size.width, size.height - c.bottom);
        Widget? arrow(Point? at, IconData icon, String label, Color colour) {
          if (at == null || free.height < 160) return null;
          var on = screenOf(h, at, free.center);
          // On a tilted map only the engine knows where something near is. Far things keep their direction.
          if (on != null && (h.cam.value?.pitch ?? 0) > 1 && (on - free.center).distance < size.longestSide * 4) {
            on = h.onScreen(at) ?? on;
          }
          final a = on == null ? null : edgeArrow(free, on);
          if (a == null) return null;
          return Positioned(
            left: a.at.dx - 22,
            top: a.at.dy - 22,
            child: FloatingCard(
              radius: 22,
              child: YfPress(
                onTap: () => h.fly(at),
                label: label,
                radius: 22,
                color: p.surface,
                child: SizedBox.square(
                  dimension: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.rotate(
                        angle: a.turn,
                        child: Align(
                          alignment: const Alignment(0, -0.95),
                          child: Icon(PhFill.caretUp, size: 14, color: colour),
                        ),
                      ),
                      Icon(icon, size: 18, color: colour),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return Stack(
          children: [
            ?arrow(h.goal.value, Ph.flag, w('Back to the target'), p.accentText),
            ?arrow(me, PhFill.navigationArrow, w('Back to where you are'), p.accent),
          ],
        );
      },
    );
  }
}

/// A strip at the right edge: slide there with the thumb of the hand that holds the phone, and the map comes closer or goes away.
class EdgeZoom extends StatelessWidget {
  const EdgeZoom({super.key, required this.hands});
  final MapHands hands;

  /// Pixels for one step of the zoom.
  static const step = 90.0;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (d) => hands.pull(-d.delta.dy / step),
      child: const SizedBox(width: 24, height: double.infinity),
    ),
  );
}
