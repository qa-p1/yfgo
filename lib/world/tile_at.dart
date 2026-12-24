import 'dart:math' as math;

import '../core/point.dart';

/// The piece of the map that a point is in: x and y.
(int, int) tileOf(Point p, int z) {
  final n = 1 << z, la = p.$2.clamp(-85.0511, 85.0511) * math.pi / 180;
  final x = ((p.$1 + 180) / 360 * n).floor(),
      y = ((1 - math.log(math.tan(la) + 1 / math.cos(la)) / math.pi) / 2 * n).floor();
  return (x.clamp(0, n - 1), y.clamp(0, n - 1));
}

/// The middle of a piece.
Point middleOf(int z, int x, int y) {
  final n = (1 << z).toDouble();
  final t = math.pi * (1 - 2 * (y + 0.5) / n);
  return ((x + 0.5) / n * 360 - 180, math.atan((math.exp(t) - math.exp(-t)) / 2) * 180 / math.pi);
}
