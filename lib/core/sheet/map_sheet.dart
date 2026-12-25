/// The sheet over the map. Every page of the phone app that lies over the map uses this one.
library;

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show Drag;
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Where the sheet rests. [low] ends exactly after [MapSheet.head], so nothing is ever cut in half.
enum SheetRest { low, half, full }

/// Moves the sheet from outside and tells the map how much of it is covered.
class MapSheetController {
  _MapSheetState? _sheet;

  /// Height of the sheet in logical pixels, on every frame. The map uses it as its lower padding, and the buttons
  /// over the map stand on it.
  final ValueNotifier<double> height = ValueNotifier(0);

  /// Where it rests, or where it is on its way to.
  final ValueNotifier<SheetRest> rest = ValueNotifier(SheetRest.low);

  void go(SheetRest to) {
    final sheet = _sheet;
    if (sheet == null) {
      rest.value = to;
    } else {
      sheet._settle(to, 0);
    }
  }

  /// Starts at the height of the sheet that was there before and goes to its own place, so that pages are one sheet that changes.
  void comeFrom(double height) => _sheet?._comeFrom(height);

  void dispose() {
    height.dispose();
    rest.dispose();
  }
}

/// How it works: the place of the sheet is one number, 0 for low, 1 for half and 2 for full, and not a height. The
/// heights are worked out new in every layout. So when the phone turns, the text grows, the head changes or the
/// keyboard opens, the sheet is still at its place, and there is no state in which it can be broken.
///
/// One recogniser takes every vertical pull on the sheet and gives it either to the sheet or to the list, also in the
/// middle of a pull. The sheet is painted at its full height and only moved, so nothing is laid out while it moves.
class MapSheet extends StatefulWidget {
  const MapSheet({
    super.key,
    required this.controller,
    required this.head,
    required this.children,
    this.bottomBar = 0,
    this.topGap = 12,
    this.color,
    this.handleColor,
  });

  final MapSheetController controller;

  /// What is seen at the low place: the search field and chips, or the name of a place. It stays on top.
  final Widget head;
  final List<Widget> children;

  /// Height of the navigation bar that lies over the lower end of the sheet, with the system's own inset.
  final double bottomBar;

  /// What stays free above the full sheet, below the system's own inset.
  final double topGap;
  final Color? color;
  final Color? handleColor;

  static const handleHeight = 20.0;

  @override
  State<MapSheet> createState() => _MapSheetState();
}

class _MapSheetState extends State<MapSheet> with SingleTickerProviderStateMixin {
  late final AnimationController _at = AnimationController.unbounded(
    vsync: this,
    value: widget.controller.rest.value.index.toDouble(),
  )..addListener(_tell);
  final ScrollController _list = ScrollController();
  final ValueNotifier<double> _head = ValueNotifier(120);
  List<double> _rests = const [120, 300, 600];
  Drag? _listDrag;
  ScrollHoldController? _listHold;
  bool _pulling = false;
  SheetRest? _beforeKeyboard;

  @override
  void initState() {
    super.initState();
    widget.controller._sheet = this;
    _head.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(MapSheet old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller._sheet = null;
      widget.controller._sheet = this;
    }
  }

  @override
  void dispose() {
    widget.controller._sheet = null;
    _at.dispose();
    _list.dispose();
    _head.dispose();
    super.dispose();
  }

  double? _before;
  void _comeFrom(double height) {
    if (!_laid) {
      _before = height;
      return;
    }
    _before = null;
    final to = widget.controller.rest.value;
    if (height < 40 || (height - _rests[to.index]).abs() < 2 || _pulling || MediaQuery.disableAnimationsOf(context))
      return;
    _at.value = _placeOf(height.clamp(_rests[0] - 40, _rests[2]));
    _settle(to, 0);
  }

  bool _laid = false;

  double _heightAt(double t) {
    if (t <= 0) return _rests[0] + t * (_rests[1] - _rests[0]);
    if (t >= 2) return _rests[2] + (t - 2) * (_rests[2] - _rests[1]);
    final i = t.floor().clamp(0, 1);
    return lerpDouble(_rests[i], _rests[i + 1], t - i)!;
  }

  double _placeOf(double height) {
    final i = height < _rests[1] ? 0 : 1;
    return i + (height - _rests[i]) / (_rests[i + 1] - _rests[i]);
  }

  /// While it is laid out nobody may hear of it.
  bool _quiet = false;
  void _tell() {
    if (!_quiet) widget.controller.height.value = _heightAt(_at.value);
  }

  /// A finger caught it while it moved, and nobody has sent it anywhere since.
  bool _held = false;

  void _settle(SheetRest to, double speed) {
    _held = false;
    widget.controller.rest.value = to;
    if (to != SheetRest.full && _list.hasClients && _list.offset != 0) _list.jumpTo(0);
    final i = _at.value.floor().clamp(0, 1);
    if (MediaQuery.disableAnimationsOf(context)) {
      _at.value = to.index.toDouble();
      return;
    }
    final spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 1);
    _at.animateWith(
      SpringSimulation(spring, _at.value, to.index.toDouble(), speed / (_rests[i + 1] - _rests[i]), snapToEnd: true),
    );
  }

  // A pull. Down is more than 0 in `dy`.

  void _down(DragDownDetails d) {
    _held = _at.isAnimating;
    _at.stop(); // a moving sheet or list can be caught
    if (_list.hasClients) _listHold = _list.position.hold(() => _listHold = null);
  }

  void _cancel() {
    // A gesture ends too when what it belongs to leaves the tree, and that is in the middle of drawing.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _cancel() : null);
      return;
    }
    _listHold?.cancel();
    // Only a sheet that was caught goes on. A button in it may have sent the sheet somewhere in this very tap.
    if (_held && !_pulling) _rest(0);
    _held = false;
  }

  void _start(DragStartDetails d) {
    _pulling = true;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_at.value >= 1.999 && _list.hasClients && _list.offset > 0) _takeList(d.globalPosition, d.sourceTimeStamp);
  }

  void _takeList(Offset at, Duration? time) {
    _listDrag = _list.position.drag(
      DragStartDetails(globalPosition: at, sourceTimeStamp: time),
      () => _listDrag = null,
    );
  }

  void _move(DragUpdateDetails d) {
    var dy = d.delta.dy;
    if (_listDrag != null) {
      if (dy > 0 && _list.offset - dy <= 0) {
        // The list is at its top: the sheet takes over, with what is left of this move.
        dy -= _list.offset;
        _listDrag?.cancel();
        _listDrag = null;
        _list.jumpTo(0);
      } else {
        _listDrag?.update(d);
        return;
      }
    }
    final now = _heightAt(_at.value);
    var next = now - dy;
    if (next >= _rests[2] && _list.hasClients && _list.position.maxScrollExtent > 0) {
      _at.value = 2;
      _takeList(d.globalPosition, d.sourceTimeStamp);
      // What is left of this move already belongs to the list.
      final left = _rests[2] - next;
      if (left < 0) {
        _listDrag?.update(
          DragUpdateDetails(
            globalPosition: d.globalPosition,
            delta: Offset(0, left),
            primaryDelta: left,
            sourceTimeStamp: d.sourceTimeStamp,
          ),
        );
      }
      return;
    }
    // Past its ends it follows more slowly, and never far.
    final low = _rests[0], full = _rests[2];
    if (next < low)
      next = math.max(low - 40, math.min(now, low) - (math.min(now, low) - next).clamp(0, double.infinity) * 0.25);
    if (next > full)
      next = math.min(full + 16, math.max(now, full) + (next - math.max(now, full)).clamp(0, double.infinity) * 0.15);
    _at.value = _placeOf(next);
  }

  void _end(DragEndDetails d) {
    _pulling = false;
    final list = _listDrag;
    if (list != null) {
      list.end(d);
      _listDrag = null;
      widget.controller.rest.value = SheetRest.full;
      return;
    }
    _listHold?.cancel();
    _rest(-(d.primaryVelocity ?? 0));
  }

  /// Lets it go with a speed in pixels a second, up is more than 0.
  void _rest(double speed) {
    final h = _heightAt(_at.value);
    SheetRest nearest(double y) =>
        SheetRest.values.reduce((a, b) => (_rests[b.index] - y).abs() < (_rests[a.index] - y).abs() ? b : a);
    final SheetRest to;
    if (speed > 350) {
      to = SheetRest.values.firstWhere((r) => _rests[r.index] > h + 4, orElse: () => SheetRest.full);
    } else if (speed < -350) {
      to = SheetRest.values.lastWhere((r) => _rests[r.index] < h - 4, orElse: () => SheetRest.low);
    } else {
      to = nearest(h + speed * 0.12);
    }
    if (to == widget.controller.rest.value && _at.value == to.index) return;
    _settle(to, speed);
  }

  void _keyboard(bool open) {
    if (open && _beforeKeyboard == null) {
      _beforeKeyboard = widget.controller.rest.value;
      if (_beforeKeyboard != SheetRest.full) _settle(SheetRest.full, 0);
    } else if (!open) {
      _beforeKeyboard = null; // it stays where the person has it
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    if ((keyboard > 0) != (_beforeKeyboard != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _keyboard(MediaQuery.viewInsetsOf(context).bottom > 0);
      });
    }
    return LayoutBuilder(
      builder: (context, box) {
        final screen = box.maxHeight;
        final top = media.padding.top + widget.topGap;
        // Each place is above the one before, on every screen, however small.
        final low = math.min(MapSheet.handleHeight + _head.value + widget.bottomBar, math.max(screen * 0.6, 80.0));
        final full = math.max(screen - top, low + 2);
        final half = (screen * 0.5).clamp(low + 1, full - 1).toDouble();
        final next = [low, half, full];
        if (next[0] != _rests[0] || next[1] != _rests[1] || next[2] != _rests[2]) {
          _rests = next;
          final before = _before;
          _laid = true;
          if (before != null && before >= 40 && !MediaQuery.disableAnimationsOf(context)) {
            // This very frame already stands where the page before stood.
            _quiet = true;
            _at.value = _placeOf(before.clamp(low - 40, full).toDouble());
            _quiet = false;
          }
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _tell();
            if (_before == null) return;
            // The head says its height only after the first frame, so it sets out one later.
            WidgetsBinding.instance
              ..addPostFrameCallback((_) {
                if (!mounted || _before == null) return;
                _before = null;
                _settle(widget.controller.rest.value, 0);
              })
              ..scheduleFrame();
          });
        }
        final colors = Theme.of(context).colorScheme;
        return AnimatedBuilder(
          animation: _at,
          builder: (context, child) => Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: full + 40,
                child: Transform.translate(offset: Offset(0, screen - _heightAt(_at.value)), child: child),
              ),
            ],
          ),
          child: RepaintBoundary(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragDown: _down,
              onVerticalDragCancel: _cancel,
              onVerticalDragStart: _start,
              onVerticalDragUpdate: _move,
              onVerticalDragEnd: _end,
              child: Material(
                color: widget.color ?? colors.surface,
                elevation: 8,
                shadowColor: colors.shadow.withValues(alpha: 0.2),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ValueListenableBuilder(
                      valueListenable: widget.controller.rest,
                      builder: (context, rest, _) => Semantics(
                        button: true,
                        label: rest == SheetRest.full ? 'Make smaller' : 'Make larger',
                        excludeSemantics: true,
                        onTap: _tap,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _tap,
                          child: SizedBox(
                            height: MapSheet.handleHeight,
                            width: double.infinity,
                            child: Center(
                              child: Container(
                                width: 40,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: widget.handleColor ?? colors.outlineVariant,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    _Measured(onHeight: (h) => _head.value = h, child: widget.head),
                    Expanded(
                      child: ListView(
                        controller: _list,
                        // The recogniser above moves the list, so the list itself takes no touch.
                        physics: NeverScrollableScrollPhysics(
                          parent: ScrollConfiguration.of(context).getScrollPhysics(context),
                        ),
                        padding: EdgeInsets.only(bottom: 40 + 16 + math.max(widget.bottomBar, keyboard)),
                        children: widget.children,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _tap() => _settle(switch (widget.controller.rest.value) {
    SheetRest.low => SheetRest.half,
    SheetRest.half => SheetRest.full,
    SheetRest.full => SheetRest.half,
  }, 0);
}

/// Tells its height after a layout in which it changed.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, super.child});
  final ValueChanged<double> onHeight;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onHeight);
  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);
  ValueChanged<double> onHeight;
  double? _last;
  @override
  void performLayout() {
    super.performLayout();
    if (size.height == _last) return;
    _last = size.height;
    WidgetsBinding.instance.addPostFrameCallback((_) => attached ? onHeight(size.height) : null);
  }
}
