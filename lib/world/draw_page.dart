import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/errors.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'save_page.dart';
import 'sizes.dart';

/// Draw a line around what you want to save. The size counts while the finger moves.
class DrawAreaPage extends ConsumerStatefulWidget {
  const DrawAreaPage({super.key});
  @override
  ConsumerState<DrawAreaPage> createState() => _DrawAreaPageState();
}

class _DrawAreaPageState extends ConsumerState<DrawAreaPage> with OnMap {
  List<Point> _line = const [];
  final _sheet = MapSheetController();
  bool _drawing = true, _circle = false, _asking = false, _again = false;
  int? _bytes;
  double _km2 = 0;
  Point? _middle;
  AppFailure? _failure;

  /// The directory of what is seen comes before the finger does, so the first size is there at once.
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _warm());
  }

  Future<void> _warm() async {
    if (!mounted) return;
    final s = YfShape.fromJson(text: squareAsk(hands.seen));
    try {
      await ref.read(sizesProvider).map(s, 15);
    } on Object {
      return; // said when a line is drawn
    }
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    if (_line.length > 2) hands.shape('area', [_line], filled: 0.14, edge: 3);
  }

  /// With the circle the finger starts in the middle and pulls it large.
  List<Point> _shaped(List<Point> l) {
    if (!_circle || l.length < 2) return l;
    _middle = l.first;
    final r = YfShape.circle(lon: l.first.$1, lat: l.first.$2, metres: metresBetween(l.first, l.last)).rings();
    return r.isEmpty ? l : r.first;
  }

  void _move(List<Point> raw) {
    final l = _shaped(raw);
    if (l.length < 3) return;
    _line = l;
    hands.shape('area', [l], filled: 0.14, edge: 3);
    unawaited(_count());
  }

  /// One question at a time: while one is asked, only the newest line waits.
  Future<void> _count() async {
    if (_asking) {
      _again = true;
      return;
    }
    _asking = true;
    try {
      do {
        _again = false;
        final s = YfShape.line(points: _line), km2 = await s.km2();
        final n = await ref.read(sizesProvider).quick(s, 15, () => mounted ? _count() : null);
        if (!mounted) return;
        setState(() {
          _km2 = km2;
          if (n != null) _bytes = n;
          _failure = null;
        });
      } while (_again);
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    } finally {
      _asking = false;
    }
  }

  void _next() {
    final m = _middle;
    context.push(
      '/offline/save',
      extra: SaveAsk(
        shape: _circle && m != null
            ? circleAsk(m, metresBetween(m, _line.first))
            : YfShape.line(points: _line).toJson(),
        name: '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final drawn = _line.length > 2;
    return MapPage(
      rest: SheetRest.low,
      controller: _sheet,
      onMap: Stack(
        children: [
          if (_drawing)
            Positioned.fill(
              child: FingerLine(
                map: hands,
                onMove: _move,
                onLine: (l) {
                  _move(l);
                  setState(() => _drawing = false);
                  _sheet.go(SheetRest.half); // what comes next is under it
                  redraw();
                  // Now the page covers more of the map: the shape comes into what is left.
                  Future<void>.delayed(
                    const Duration(milliseconds: 350),
                    () => mounted && onTop && !_drawing ? hands.fit(_line) : null,
                  ).ignore();
                },
              ),
            ),
          if (_drawing)
            SafeArea(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: IgnorePointer(
                    child: MapChip(
                      icon: Ph.handPointing,
                      label: _circle ? w('Pull from the middle') : w('Draw around it with a finger'),
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('Draw an area')),
          Semantics(
            liveRegion: !_drawing,
            child: Text(
              !drawn
                  ? (_circle ? w('Pull a circle') : w('Draw a line around it'))
                  : _bytes == null
                  ? w('Counting')
                  : a.bytes(_bytes!),
              style: YfType.display.copyWith(color: p.ink),
            ),
          ),
          Text(
            drawn
                ? w('{area} of map. Search and ways are added next.', {'area': a.area(_km2 * 1e6)})
                : w('A street, a city or half a country. The size counts while you draw.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          if (_failure != null) Text(_failure!.say, style: YfType.caption.copyWith(color: p.warn)),
        ],
      ),
      children: [
        if (drawn && !_drawing) YfPrimaryButton(label: w('Choose what goes in'), icon: Ph.arrowRight, onTap: _next),
        YfSegmented<bool>(
          value: _circle,
          values: const [false, true],
          labels: [w('A line'), w('A circle')],
          onChanged: (v) => _clear(circle: v),
        ),
        if (drawn && !_drawing) YfQuietButton(icon: Ph.scribble, label: w('Draw again'), onPage: true, onTap: _clear),
        CalmCard(
          w('Two fingers move the map.'),
          icon: Ph.handGrabbing,
          detail: w('Go to the place first, or make it small to draw around a whole state.'),
        ),
      ],
    );
  }

  void _clear({bool? circle}) {
    setState(() {
      _circle = circle ?? _circle;
      _drawing = true;
      _line = const [];
      _bytes = null;
      _middle = null;
      _km2 = 0;
    });
    _sheet.go(SheetRest.low);
    hands.wipe(overlays);
  }
}
