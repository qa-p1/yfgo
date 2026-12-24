import 'package:flutter/widgets.dart';

/// How much of the map lies under pages: the sheet from below, the panel from the side, a banner from above. The map moves
/// its middle by it, and the buttons and the credit stand on it. The page on top writes it, on every frame.
abstract final class Covered {
  static final ValueNotifier<EdgeInsets> now = ValueNotifier(EdgeInsets.zero);

  /// The page that writes now: only the one on top may.
  static Object? _owner;
  static void take(Object owner) => _owner = owner;
  static void leave(Object owner) => _owner == owner ? _owner = null : null;
  static void set(Object owner, EdgeInsets e) {
    if (_owner == owner && now.value != e) now.value = e;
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
