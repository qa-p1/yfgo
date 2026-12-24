import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/words/words.dart';
import '../looks/kind_colours.dart';

/// A code that any camera reads, always dark on white so that it can be read.
class QrCard extends StatelessWidget {
  const QrCard(this.data, {super.key, this.size = 220});
  final String data;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: w('A code to scan'),
    child: Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: signEdge, borderRadius: BorderRadius.circular(YfRadii.chip)),
      child: CustomPaint(painter: _QrPainter(data)),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data) : _code = QrImage(QrCode(payload: QrPayload.fromString(data)));
  final String data;
  final QrImage _code;
  @override
  void paint(Canvas canvas, Size size) {
    final n = _code.moduleCount, c = size.width / n, ink = Paint()..color = signInk;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // A hair wider, or thin white lines are seen between them.
        if (_code.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * c, y * c, c + 0.3, c + 0.3), ink);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
