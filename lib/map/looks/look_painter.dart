import 'package:flutter/rendering.dart';

import 'kind_colours.dart';
import 'look.dart';

/// A small piece of a made up city in the colours of a look: a park, a river, two streets.
class LookPainter extends CustomPainter {
  const LookPainter(this.look);
  final Look look;

  static Color _of(String c) {
    if (c.startsWith('#')) return colourOf(c);
    final n = RegExp(r'[\d.]+').allMatches(c).map((m) => double.parse(m[0]!)).toList();
    return Color.fromRGBO(n[0].toInt(), n[1].toInt(), n[2].toInt(), n[3]);
  }

  @override
  void paint(Canvas canvas, Size s) {
    final u = s.width / 80;
    canvas
      ..scale(u)
      ..drawRect(const Rect.fromLTWH(0, 0, 80, 80), Paint()..color = _of(look.land))
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(9, 10, 26, 22), const Radius.circular(5)),
        Paint()..color = _of(look.green),
      )
      ..drawPath(
        Path()
          ..moveTo(0, 56)
          ..cubicTo(24, 46, 40, 74, 80, 66)
          ..lineTo(80, 80)
          ..lineTo(0, 80)
          ..close(),
        Paint()..color = _of(look.water),
      );
    void street(Offset a, Offset b, double w, String fill, String edge) {
      canvas
        ..drawLine(
          a,
          b,
          Paint()
            ..strokeWidth = w + 2.4
            ..color = _of(edge),
        )
        ..drawLine(
          a,
          b,
          Paint()
            ..strokeWidth = w
            ..color = _of(fill),
        );
    }

    street(const Offset(0, 41), const Offset(80, 41), 6, look.road, look.edge);
    street(const Offset(52, 0), const Offset(52, 80), 8, look.big, look.bigEdge);
    if (look.name == 'Metro') {
      canvas
        ..drawLine(
          const Offset(6, 74),
          const Offset(74, 8),
          Paint()
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round
            ..color = kindColour('metro', 'move'),
        )
        ..drawCircle(const Offset(40, 41), 6, Paint()..color = signInk)
        ..drawCircle(const Offset(40, 41), 3.6, Paint()..color = signEdge);
    }
  }

  @override
  bool shouldRepaint(LookPainter old) => old.look != look;
}
