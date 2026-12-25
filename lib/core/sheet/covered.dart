import 'dart:async';

import 'package:flutter/widgets.dart';

/// How much of the map lies under pages: the sheet from below, the panel from the side, a banner from above. The map moves
/// its middle by it, and the buttons and the credit stand on it. The page on top writes it, on every frame.
abstract final class Covered {
  static final ValueNotifier<EdgeInsets> now = ValueNotifier(EdgeInsets.zero);

  /// The same once nothing moves any more. The map takes this one: it would have to draw itself anew for every step of a sheet.
  static final ValueNotifier<EdgeInsets> rest = ValueNotifier(EdgeInsets.zero);
  static const calm = Duration(milliseconds: 60);
  static Timer? _calm;

  /// The page that writes now: only the one on top may.
  static Object? _owner;
  static void take(Object owner) => _owner = owner;
  static bool isOf(Object owner) => _owner == owner;
  static void leave(Object owner) {
    if (_owner != owner) return;
    _owner = null;
    _calm?.cancel(); // the page that comes says it anew
  }

  static void set(Object owner, EdgeInsets e) {
    if (_owner != owner || now.value == e && rest.value == e) return;
    now.value = e;
    _calm?.cancel();
    _calm = Timer(calm, () => rest.value = now.value);
  }
}

/// Bars that always lie over the pages: the bottom bar of a phone, the rail of a computer.
class Bars extends InheritedWidget {
  const Bars({super.key, required this.bottom, required this.side, required super.child});
  final double bottom;
  final double side;

  static Bars? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Bars>();
  @override
  bool updateShouldNotify(Bars old) => old.bottom != bottom || old.side != side;
}
