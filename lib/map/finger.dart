import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/words/words.dart';
import 'geo.dart';
import 'yf_map.dart';

/// Takes one finger over the map and makes a line of it, for drawing. While it is there one finger does not move the map.
/// Two fingers, or the wheel, still zoom.
class FingerLine extends ConsumerStatefulWidget {
  const FingerLine({super.key, required this.onLine});

  /// Called while the finger moves, and once with `done`.
  final void Function(List<Point> line, bool done) onLine;
  @override
  ConsumerState<FingerLine> createState() => _FingerLineState();
}

class _FingerLineState extends ConsumerState<FingerLine> {
  final List<Point> _line = [];
  Offset? _last;

  void _add(Offset on) {
    if (_last != null && (on - _last!).distance < 5) return;
    _last = on;
    final box = context.findRenderObject()! as RenderBox;
    final p = ref.read(mapProvider).under(box.localToGlobal(on)) ?? _guess(box.localToGlobal(on));
    if (p != null) _line.add(p);
    if (_line.length > 1) widget.onLine(List.of(_line), false);
  }

  /// Without a map engine, in tests: north is up and the middle of the screen is the middle of the map.
  Point? _guess(Offset o) {
    final c = ref.read(mapProvider).cam.value, s = MediaQuery.sizeOf(context);
    if (c == null || !YfMap.plain) return null;
    final per = 360 / (512 * math.pow(2, c.zoom));
    return (
      c.at.$1 + (o.dx - s.width / 2) * per,
      c.at.$2 - (o.dy - s.height / 2) * per * math.cos(c.at.$2 * math.pi / 180),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: w('Draw here with one finger'),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) {
        _line.clear();
        _last = null;
        _add(d.localPosition);
      },
      onPanUpdate: (d) => _add(d.localPosition),
      onPanEnd: (_) {
        if (_line.length > 2) widget.onLine(List.of(_line), true);
      },
      child: const SizedBox.expand(),
    ),
  );
}
