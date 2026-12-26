import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/spot.dart';
import 'geo.dart';
import 'hands.dart';
import 'kinds.dart';
import 'style.dart' show hex;
import 'yf_map.dart';

/// For a page that draws on the map. What it draws is there while the page is on top, goes when another page lies over it, and is
/// drawn again when that one goes. Two pages never mix their marks.
mixin OnMap<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  static OnMap? _owner;
  late final MapHands hands = ref.read(mapProvider);
  bool _top = false;

  /// What this page draws on.
  List<String> get overlays => const ['pins', 'dots'];

  /// Draws everything. Called when the page comes to the top. Call [redraw] when something changed.
  void drawOnMap();

  /// Gives back whether it took the tap. Else the place under the finger opens.
  bool onMapTap(MapTap tap) => false;

  bool get onTop => _owner == this;
  void Function()? _aim;

  /// Moves the map with [go]: at once while the page is on top, else as soon as it is. Answers may be here before the page is.
  void aim(void Function() go) {
    if (!mounted) return;
    if (onTop) return go();
    _aim = go;
  }

  void redraw() {
    if (mounted && onTop) drawOnMap();
  }

  void _take() {
    if (!mounted || onTop || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    _owner?._leave();
    _owner = this;
    hands.onTap = (t) => mounted && onMapTap(t);
    drawOnMap();
    final go = _aim;
    _aim = null;
    go?.call();
  }

  void _leave() {
    if (!onTop) return;
    _owner = null;
    hands.onTap = null;
    hands.wipe(overlays);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final top = ModalRoute.isCurrentOf(context) ?? true;
    if (top && !_top) WidgetsBinding.instance.addPostFrameCallback((_) => _take());
    _top = top;
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }
}

/// Puts places on the map: the first ones as pins with their sign, the others as dots. A tap on one opens it.
void showSpots(MapHands hands, List<Spot> spots, {int pins = 12, List<Pin> also = const []}) {
  hands
    ..mark([
      ...also,
      for (final (i, s) in spots.take(pins).indexed)
        Pin(s.at, icon: s.kind, text: titleOf(s), id: 's$i', size: 0.72, order: 100 - i, spot: s),
    ])
    ..put(
      'dots',
      collection([
        for (final (i, s) in spots.skip(pins).indexed)
          pointAt(s.at, {'c': hex(Kinds.of(s.kind).colour), 'r': 6, 'id': 'd$i'}),
      ]),
    )
    ..know({for (final (i, s) in spots.skip(pins).indexed) 'd$i': s});
}
