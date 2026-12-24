import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A line over a soft field of its colour.
class ClimbPainter extends CustomPainter {
  ClimbPainter(this.values, {required this.line, this.at, required this.dot, this.least = 20});
  final List<double> values;
  final Color line, dot;
  final double? at;

  /// Less than this between the lowest and the highest is not stretched over the whole picture.
  final double least;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final low = values.reduce(math.min), high = values.reduce(math.max);
    // A flat way looks flat.
    final span = math.max(high - low, least);
    double y(double v) => size.height - 4 - (v - low) / span * (size.height - 10);
    double x(int i) => i / (values.length - 1) * size.width;
    final path = Path()..moveTo(0, y(values.first));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(x(i), y(values[i]));
    }
    final field = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas
      ..drawPath(field, Paint()..color = line.withValues(alpha: 0.16))
      ..drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round,
      );
    final t = at;
    if (t != null) {
      final f = t * (values.length - 1), i = f.floor().clamp(0, values.length - 2);
      final v = values[i] + (values[i + 1] - values[i]) * (f - i);
      final o = Offset(t * size.width, y(v));
      canvas
        ..drawCircle(o, 6.5, Paint()..color = dot)
        ..drawCircle(o, 4.5, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(ClimbPainter old) => old.values != values || old.at != at || old.line != line;
}
