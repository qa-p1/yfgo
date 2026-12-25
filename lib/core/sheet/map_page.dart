import 'package:flutter/rendering.dart' show BoxParentData, RenderShiftedBox;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../leave.dart';
import '../words/words.dart';
import 'covered.dart';
import 'map_sheet.dart';
import 'side_panel.dart';

/// Every page over the map. It is the sheet on a phone, and the panel at the side when the window is wide or the phone lies
/// sideways. [head] is what is always seen, [children] the list under it. [onMap] floats over the free part of the map.
class MapPage extends StatefulWidget {
  const MapPage({
    super.key,
    this.head = const SizedBox.shrink(),
    this.children = const [],
    this.onMap,
    this.rest = SheetRest.half,
    this.controller,
    this.bottom,
    this.top = 0,
    this.gap = YfSpace.blocks,
  });

  final Widget head;
  final List<Widget> children;
  final Widget? onMap;

  /// Where the sheet rests at first.
  final SheetRest rest;
  final MapSheetController? controller;

  /// Stays over the lower end of the page: the one strong button of a long page.
  final Widget? bottom;

  /// What a banner of the page covers at the top of the map.
  final double top;

  /// Between two blocks of [children].
  final double gap;

  /// The side panel is used from this width on, or when the screen is lower than wide.
  static bool atSide(Size s) => s.width >= YfSize.wide || (s.width > s.height && s.width >= 560);

  @override
  State<MapPage> createState() => MapPageState();
}

class MapPageState extends State<MapPage> with SingleTickerProviderStateMixin {
  late final MapSheetController sheet = widget.controller ?? (MapSheetController()..rest.value = widget.rest);
  bool _side = false, _top = false;

  /// What is on the page comes in softly, one block after the other.
  late final AnimationController _come = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void initState() {
    super.initState();
    sheet.height.addListener(_tell);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _side = MapPage.atSide(MediaQuery.sizeOf(context));
    // Only the page on top says what is covered. When it comes back to the top it says it again.
    final top = ModalRoute.isCurrentOf(context) ?? true;
    if (top && !_top) {
      final before = Covered.now.value.bottom, calm = MediaQuery.disableAnimationsOf(context);
      // A small window over this page took nothing from it: the sheet is where it was.
      if (!_side && before > 0 && !Covered.isOf(this)) sheet.comeFrom(before);
      calm ? _come.value = 1 : _come.forward(from: 0);
    }
    _top = top;
    if (top) {
      Covered.take(this);
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _tell() : null);
    }
  }

  @override
  void didUpdateWidget(MapPage old) {
    super.didUpdateWidget(old);
    if (old.top != widget.top) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _tell() : null);
  }

  void _tell() {
    if (!mounted) return;
    // The sheet may be moved while pages are drawn, as when a small window over it closes. Then it is said right after.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
      return;
    }
    final bars = Bars.of(context);
    Covered.set(
      this,
      _side
          ? EdgeInsets.only(left: (bars?.side ?? 0) + SidePanel.width, top: widget.top)
          : EdgeInsets.only(bottom: sheet.height.value, top: widget.top),
    );
  }

  @override
  void dispose() {
    _come.dispose();
    sheet.height.removeListener(_tell);
    Covered.leave(this);
    if (widget.controller == null) sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, bars = Bars.of(context);
    final under = widget.bottom == null ? 0.0 : YfSize.primary + 28;
    final safe = MediaQuery.paddingOf(context).bottom;
    final bar = (bars?.bottom ?? 0) > 0 ? bars!.bottom : safe;
    const side = EdgeInsets.symmetric(horizontal: 18);
    final children = [
      for (final (i, c) in widget.children.indexed)
        Padding(
          padding: side,
          child: _Comes(
            _come,
            i,
            child: GapAbove(
              gap: i == 0 ? 0 : widget.gap,
              child: _Grows(child: c),
            ),
          ),
        ),
    ];
    final head = Padding(
      padding: side.copyWith(bottom: 14),
      child: _Comes(_come, 0, up: 0, child: widget.head),
    );
    // A tap beside the field closes the keyboard, and so does the return key.
    return Listener(
      behavior: HitTestBehavior.translucent,
      child: Stack(
        children: [
          if (widget.onMap != null)
            ValueListenableBuilder(
              valueListenable: Covered.now,
              builder: (context, c, child) => Positioned.fill(left: c.left, bottom: c.bottom, child: child!),
              child: widget.onMap!,
            ),
          if (_side)
            Positioned(
              left: bars?.side ?? 0,
              top: 0,
              bottom: 0,
              width: SidePanel.width,
              child: SidePanel(head: head, bottomGap: under, children: children),
            )
          else
            Positioned.fill(
              child: MapSheet(
                controller: sheet,
                head: head,
                bottomBar: bar + (widget.bottom == null ? 0 : under),
                color: p.bg,
                handleColor: p.line,
                children: children,
              ),
            ),
          if (widget.bottom != null)
            Positioned(
              left: _side ? (bars?.side ?? 0) : 0,
              right: _side ? null : 0,
              width: _side ? SidePanel.width : null,
              bottom: 0,
              child: ColoredBox(
                color: p.bg,
                child: Padding(padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + bar), child: widget.bottom!),
              ),
            ),
        ],
      ),
    );
  }
}

/// Comes in when its page opens: fades and moves up a little, later for those further down. Costs nothing once it is there.
class _Comes extends StatelessWidget {
  const _Comes(this.come, this.index, {this.up = 14, required this.child});
  final Animation<double> come;
  final int index;
  final double up;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final from = index.clamp(0, 7) * 0.07;
    final c = CurveTween(curve: Interval(from, from + 0.5, curve: Curves.easeOutCubic));
    return AnimatedBuilder(
      animation: come,
      child: child,
      builder: (context, child) {
        final t = c.evaluate(come);
        return Opacity(
          opacity: t,
          alwaysIncludeSemantics: true,
          child: Transform.translate(offset: Offset(0, up * (1 - t)), child: child),
        );
      },
    );
  }
}

/// A block that gets taller or shorter does it softly: a list that arrived, a row that went.
class _Grows extends StatelessWidget {
  const _Grows({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(
          duration: YfMotion.standard,
          curve: YfMotion.curve,
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          child: child,
        );
}

/// Room above a block, and none when the block has nothing to show now.
class GapAbove extends SingleChildRenderObjectWidget {
  const GapAbove({super.key, required this.gap, super.child});
  final double gap;
  @override
  RenderObject createRenderObject(BuildContext context) => _GapAbove(gap);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _GapAbove).gap = gap;
}

class _GapAbove extends RenderShiftedBox {
  _GapAbove(this._gap) : super(null);
  double _gap;
  set gap(double v) {
    if (_gap == v) return;
    _gap = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(constraints.widthConstraints(), parentUsesSize: true);
    final up = c.size.height == 0 ? 0.0 : _gap;
    (c.parentData! as BoxParentData).offset = Offset(0, up);
    size = constraints.constrain(Size(c.size.width, c.size.height + up));
  }
}

/// The first line of a page that was opened from another: back, the title, and up to three signs.
class PageTop extends StatelessWidget {
  const PageTop(this.title, {super.key, this.actions = const [], this.onBack, this.back = true});
  final String title;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final bool back;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: YfSize.minTap),
    child: Row(
      children: [
        if (back)
          Transform.translate(
            offset: Offset(Directionality.of(context) == TextDirection.rtl ? 8 : -8, 0),
            child: YfIconButton(
              icon: Directionality.of(context) == TextDirection.rtl ? Ph.arrowRight : Ph.arrowLeft,
              label: w('Back'),
              onTap: onBack ?? () => leave(context),
            ),
          ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: YfType.title.copyWith(color: context.yf.ink),
            ),
          ),
        ),
        ...actions,
      ],
    ),
  );
}
