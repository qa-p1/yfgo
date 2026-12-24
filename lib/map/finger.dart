import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../core/point.dart';
import 'hands.dart';

/// Lies over the map while somebody draws a line with a finger. Two fingers still move the map. The points come as places on
/// earth, thinned so that a long line stays quick.
class FingerLine extends StatefulWidget {
  const FingerLine({super.key, required this.map, required this.onLine, this.onMove});
  final MapHands map;

  /// The whole line when the finger leaves.
  final ValueChanged<List<Point>> onLine;

  /// The line so far.
  final ValueChanged<List<Point>>? onMove;

  @override
  State<FingerLine> createState() => _FingerLineState();
}

class _FingerLineState extends State<FingerLine> {
  final List<Point> _line = [];
  Offset? _last;

  void _add(Offset global) {
    if (_last != null && (global - _last!).distance < 5) return;
    _last = global;
    final p = widget.map.under(global);
    if (p == null) return;
    _line.add(p);
    widget.onMove?.call(List.of(_line));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onPanStart: (d) {
      _line.clear();
      _last = null;
      _add(d.globalPosition);
    },
    onPanUpdate: (d) => _add(d.globalPosition),
    onPanEnd: (_) {
      final l = List.of(_line);
      _line.clear();
      if (l.length > 2) widget.onLine(l);
    },
    child: const SizedBox.expand(),
  );
}
