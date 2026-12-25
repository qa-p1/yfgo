import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';
import 'package:yf_kit/yf_kit.dart';

import '../words/words.dart';
import 'colours.dart';

/// A code that a gate or another phone reads: always dark on light, also in the dark look.
class CodeView extends StatelessWidget {
  const CodeView(this.text, {super.key, this.size = 220});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: w('A code to scan'),
    child: Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: codePaper, borderRadius: BorderRadius.circular(YfRadii.chip)),
      child: CustomPaint(painter: _CodePainter(text)),
    ),
  );
}

class _CodePainter extends CustomPainter {
  _CodePainter(this.text) : _code = QrImage(QrCode(payload: QrPayload.fromString(text)));
  final String text;
  final QrImage _code;
  @override
  void paint(Canvas canvas, Size size) {
    final n = _code.moduleCount, c = size.width / n, ink = Paint()..color = codeInk;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        // A hair wider, or thin white lines are seen between them.
        if (_code.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * c, y * c, c + 0.3, c + 0.3), ink);
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter old) => old.text != text;
}
