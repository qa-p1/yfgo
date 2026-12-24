import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/spot.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/style.dart';
import '../world/ride_view.dart';
import '../world/rides.dart';
import '../world/ways.dart';

/// Draws a way or a ride with the others in grey, the stops and the target.
void drawWays(
  MapHands map,
  YfPalette p, {
  Way? way,
  Ride? ride,
  List<Way> others = const [],
  Spot? to,
  List<Spot> stops = const [],
  bool flag = true,
}) {
  map.put(
    'alts',
    collection([
      for (final (i, o) in others.indexed)
        if (!identical(o, way)) lineOf(o.line, {'i': i}),
    ]),
  );
  if (way != null) {
    final foot = way.travel == Travel.walk;
    map.put(
      'route',
      collection([
        lineOf(way.line, {if (foot) 'dash': 1}),
        // From the street to the door.
        if (to != null && metresBetween(way.line.last, to.at) > 12) lineOf([way.line.last, to.at], {'dash': 1}),
      ]),
    );
    map.wipe(['dots']);
  } else if (ride != null) {
    map
      ..put(
        'route',
        collection([
          for (final x in ride.parts)
            if (x.line.length > 1)
              x.vehicle == null ? lineOf(x.line, {'dash': 1}) : lineOf(x.line, {'c': hex(lineColour(x.vehicle!, p))}),
        ]),
      )
      ..put(
        'dots',
        collection([
          for (final x in ride.rides)
            if (x.stops.isNotEmpty) ...[
              pointAt(x.stops.first.at, {'c': hex(lineColour(x.vehicle!, p)), 'r': 6, 't': x.stops.first.name}),
              pointAt(x.stops.last.at, {'c': hex(lineColour(x.vehicle!, p)), 'r': 6, 't': x.stops.last.name}),
            ],
        ]),
      );
  } else {
    map.wipe(['route', 'dots']);
  }
  map.mark([
    for (final (i, s) in stops.indexed) Pin(s.at, icon: '${i + 1}', id: 'stop $i'),
    if (to != null) Pin(to.at, icon: flag ? 'flag' : to.kind, id: 'to', order: 9),
  ]);
}

/// Whether a finger there means the line: 22 px beside it are still on it.
bool overLine(MapHands map, Way way, Offset o) {
  final a = map.under(o), b = map.under(o + const Offset(22, 0));
  return a != null && b != null && way.nearest(a).$2 < metresBetween(a, b);
}

/// Lets a finger pull the line of a way: hold it for a moment, or press with a mouse, and it bends to where the finger goes.
/// Everything beside the line goes to the map.
class PullLine extends StatefulWidget {
  const PullLine({
    super.key,
    required this.map,
    required this.way,
    required this.onGrab,
    required this.onPull,
    required this.onLetGo,
    required this.onLeave,
  });
  final MapHands map;
  final Way? way;
  final bool Function(Point at) onGrab;
  final void Function(Point at) onPull, onLetGo;
  final VoidCallback onLeave;

  @override
  State<PullLine> createState() => _PullLineState();
}

class _PullLineState extends State<PullLine> {
  Timer? _next;
  Point? _at;
  Offset _where = Offset.zero;

  bool _near(Offset o) => widget.way != null && overLine(widget.map, widget.way!, o);

  Drag? _start(Offset global) {
    _where = global;
    final p = widget.map.under(global);
    if (p == null || !widget.onGrab(p)) return null;
    HapticFeedback.mediumImpact();
    _at = p;
    return _Pull(this);
  }

  void _move(Offset by) {
    _where += by;
    _at = widget.map.under(_where) ?? _at;
    widget.map.put(
      'dots',
      collection([
        if (_at != null) pointAt(_at!, {'r': 10}),
      ]),
    );
    // A new way each 60 ms at most, as the plan says.
    _next ??= Timer(const Duration(milliseconds: 60), () {
      _next = null;
      final p = _at;
      if (p != null && mounted) widget.onPull(p);
    });
  }

  void _end({required bool done}) {
    _next?.cancel();
    _next = null;
    widget.map.wipe(['dots']);
    final p = _at;
    _at = null;
    done && p != null ? widget.onLetGo(p) : widget.onLeave();
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _OnlyNear(
    near: _near,
    child: RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        DelayedMultiDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<DelayedMultiDragGestureRecognizer>(
          () => DelayedMultiDragGestureRecognizer(
            delay: const Duration(milliseconds: 170),
            supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.mouse},
          ),
          (r) => r.onStart = _start,
        ),
        ImmediateMultiDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<ImmediateMultiDragGestureRecognizer>(
          () => ImmediateMultiDragGestureRecognizer(supportedDevices: const {PointerDeviceKind.mouse}),
          (r) => r.onStart = _start,
        ),
      },
    ),
  );
}

class _Pull extends Drag {
  _Pull(this.of);
  final _PullLineState of;
  @override
  void update(DragUpdateDetails details) => of.mounted ? of._move(details.delta) : null;
  @override
  void end(DragEndDetails details) => of.mounted ? of._end(done: true) : null;
  @override
  void cancel() => of.mounted ? of._end(done: false) : null;
}

/// Takes part in a touch only where [near] says so, and lets the map have it too.
class _OnlyNear extends SingleChildRenderObjectWidget {
  const _OnlyNear({required this.near, super.child});
  final bool Function(Offset global) near;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOnlyNear(near);
  @override
  void updateRenderObject(BuildContext context, _RenderOnlyNear renderObject) => renderObject.near = near;
}

class _RenderOnlyNear extends RenderProxyBox {
  _RenderOnlyNear(this.near);
  bool Function(Offset global) near;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position) && near(localToGlobal(position))) super.hitTest(result, position: position);
    return false;
  }
}
