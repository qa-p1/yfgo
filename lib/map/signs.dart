import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:yf_kit/yf_kit.dart';

import '../core/ui/colours.dart';
import 'kinds.dart';
import 'looks/kind_colours.dart';

/// Paints the signs of the map the first time the map wants them: `k-cafe` a round sign, `pin-cafe` a pin with it, `pin-3`
/// a pin with a number, `pin-flag` the target, `me` you, `arrow` you while you move, `plane`.
abstract final class Signs {
  /// The accent of the person's theme.
  /// It is black on a light map and white on a dark one, so what stands around it is [onAccent] and never plain white.
  static Color accent = yfgoLight.accent;
  static Color onAccent = yfgoLight.onAccent;

  static Future<void> resolve(ml.StyleController style, String id) async {
    if (id.startsWith('k-')) return _paint(style, id, 24, 24, (c) => _round(c, Kinds.of(id.substring(2))));
    if (id.startsWith('pin-')) return _paint(style, id, 48, 58, (c) => _pin(c, id.substring(4)));
    switch (id) {
      case 'me':
        return _paint(style, id, 60, 60, _me);
      case 'arrow':
        return _paint(style, id, 60, 60, _arrow);
      case 'plane':
        return _paint(style, id, 36, 36, (c) {
          _icon(c, PhFill.airplane, 28, signInk, const Offset(18, 18), stroke: 4);
          _icon(c, PhFill.airplane, 28, signEdge, const Offset(18, 18));
        });
    }
  }

  static Future<void> _paint(ml.StyleController s, String id, double w, double h, void Function(Canvas c) p) =>
      s.addImageFromCanvas(id: id, width: w, height: h, painter: p);

  static void _icon(Canvas c, IconData icon, double size, Color colour, Offset at, {double stroke = 0}) {
    final p = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: size,
          height: 1,
          color: stroke == 0 ? colour : null,
          foreground: stroke == 0
              ? null
              : (Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeJoin = StrokeJoin.round
                  ..strokeWidth = stroke
                  ..color = colour),
        ),
      ),
    )..layout();
    p.paint(c, at - Offset(p.width / 2, p.height / 2));
    p.dispose();
  }

  static void _round(Canvas c, Kind k) {
    const m = Offset(12, 12);
    c.drawCircle(m, 11.5, Paint()..color = signEdge);
    c.drawCircle(m, 10, Paint()..color = k.colour);
    _icon(c, k.icon, 12.5, signEdge, m);
  }

  static void _pin(Canvas c, String what) {
    final number = int.tryParse(what);
    final own = number != null || what == 'flag' || what == 'here';
    final k = own ? null : Kinds.of(what);
    final colour = k?.colour ?? accent, on = own ? onAccent : signEdge;
    const m = Offset(24, 23);
    Path drop(double r, double tip) {
      final p = Path()..addOval(Rect.fromCircle(center: m, radius: r));
      const a = 0.62;
      final l = m + Offset(-math.sin(a) * r, math.cos(a) * r), q = m + Offset(math.sin(a) * r, math.cos(a) * r);
      return Path.combine(
        PathOperation.union,
        p,
        Path()
          ..moveTo(l.dx, l.dy)
          ..quadraticBezierTo(m.dx - 3, tip - 4, m.dx, tip)
          ..quadraticBezierTo(m.dx + 3, tip - 4, q.dx, q.dy)
          ..close(),
      );
    }

    c.drawShadow(drop(20, 53), signInk, 2.5, false);
    c.drawPath(drop(21, 56), Paint()..color = on);
    c.drawPath(drop(18.5, 52), Paint()..color = colour);
    if (number != null) {
      final p = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: what,
          style: YfType.strong.copyWith(color: on, fontSize: number > 9 ? 15 : 17, height: 1),
        ),
      )..layout();
      p.paint(c, m - Offset(p.width / 2, p.height / 2));
      p.dispose();
    } else {
      _icon(c, own ? (what == 'flag' ? PhFill.flagCheckered : PhFill.mapPin) : k!.icon, 21, on, m);
    }
  }

  static void _me(Canvas c) {
    const m = Offset(30, 30);
    // The light in front says which way you look.
    final cone = Path()
      ..moveTo(30, 30)
      ..lineTo(14, 3)
      ..quadraticBezierTo(30, -4, 46, 3)
      ..close();
    c.drawPath(
      cone,
      Paint()
        ..shader = RadialGradient(colors: [accent.withValues(alpha: 0.5), accent.withValues(alpha: 0)])
            .createShader(Rect.fromCircle(center: m, radius: 30)),
    );
    c.drawCircle(m, 12, Paint()..color = signShadow);
    c.drawCircle(m, 11, Paint()..color = onAccent);
    c.drawCircle(m, 8, Paint()..color = accent);
  }

  static void _arrow(Canvas c) {
    c.drawCircle(const Offset(30, 31), 21, Paint()..color = signShadow);
    c.drawCircle(const Offset(30, 30), 20, Paint()..color = onAccent);
    final p = Path()
      ..moveTo(30, 15)
      ..lineTo(41, 42)
      ..lineTo(30, 36.5)
      ..lineTo(19, 42)
      ..close();
    c.drawPath(
      p,
      Paint()
        ..color = accent
        ..strokeJoin = StrokeJoin.round,
    );
  }
}
