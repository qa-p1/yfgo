import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/way_colours.dart';
import '../map/style.dart';
import '../map/yf_map.dart';
import '../world/ways.dart';

/// The climb as a picture, and the streets of the way. Slide along it and a dot runs on the map.
class HeightsCard extends ConsumerStatefulWidget {
  const HeightsCard({super.key, required this.way});
  final Way way;
  @override
  ConsumerState<HeightsCard> createState() => _HeightsCardState();
}

class _HeightsCardState extends ConsumerState<HeightsCard> {
  late final MapHands map;
  bool _top = true;

  @override
  void initState() {
    super.initState();
    map = ref.read(mapProvider);
  }

  /// The page came back to the top: what this card draws is drawn again, after the page has drawn.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final top = ModalRoute.isCurrentOf(context) ?? true;
    if (top && !_top) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted && _colours > 0 ? _paint(_colours) : null);
      });
    }
    _top = top;
  }

  static const points = 80;
  late List<double> _profile = _heights();
  double _at = 0;
  bool _slid = false;

  /// 0 none, 1 steepness, 2 surface, 3 traffic.
  int _colours = 0;

  List<double> _heights() => widget.way.core.heights().isEmpty ? const [] : widget.way.core.profile(steps: points);

  @override
  void didUpdateWidget(HeightsCard old) {
    super.didUpdateWidget(old);
    if (old.way != widget.way) {
      _profile = _heights();
      _at = 0;
      _slid = false;
      if (_colours > 0) _paint(_colours);
      ref.read(mapProvider).wipe(['dots']);
    }
  }

  @override
  void dispose() {
    if (_top) map.wipe(['dots', 'lines']);
    super.dispose();
  }

  void _slide(double v) {
    setState(() {
      _at = v;
      _slid = true;
    });
    final (p, _) = widget.way.at(v * widget.way.along.last);
    map.put(
      'dots',
      collection([
        pointAt(p, {'r': 9}),
      ]),
    );
  }

  void _paint(int what) {
    setState(() => _colours = what);
    if (what == 0) return map.wipe(['lines']);
    final way = widget.way;
    map.put(
      'lines',
      collection([
        for (final h in way.core.hardness())
          () {
            final (a, i) = way.at(h.from);
            final (b, j) = way.at(h.to);
            final c = switch (what) {
              1 => h.climb,
              2 => h.surface,
              _ => h.traffic,
            };
            return lineOf(
              [a, ...way.line.sublist(math.min(i, way.line.length), math.max(math.min(j, way.line.length), i)), b],
              {'c': hex(hardColours[c.index]), 'w': 6},
            );
          }(),
      ]),
    );
  }

  YfPiece? get _piece {
    final m = _at * widget.way.along.last;
    var s = 0.0;
    for (final p in widget.way.pieces) {
      s += p.metres;
      if (m <= s) return p;
    }
    return widget.way.pieces.lastOrNull;
  }

  static String _kind(YfStreetKind k) => switch (streetClass(k)) {
    0 => w('Main road'),
    1 => w('Wide street'),
    2 => w('Small street'),
    _ => k == YfStreetKind.steps ? w('Stairs') : (k == YfStreetKind.ferry ? w('Ferry') : w('Path')),
  };
  static String? _surface(YfSurface s) => switch (s) {
    YfSurface.smooth => w('smooth'),
    YfSurface.stones => w('paving stones'),
    YfSurface.cobbles => w('cobbles'),
    YfSurface.gravel => w('gravel'),
    YfSurface.ground => w('earth'),
    YfSurface.soft => w('sand or mud'),
    YfSurface.unknown => null,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), a = widget.way.about, way = widget.way;
    final metres = [0.0, 0.0, 0.0, 0.0];
    for (final x in way.pieces) {
      metres[streetClass(x.kind)] += x.metres;
    }
    final all = metres.fold(0.0, (s, v) => s + v);
    final bike = way.travel == Travel.bike, here = _piece;
    final text = !_slid || here == null
        ? w('Slide to look along the way')
        : [
            m.way(_at * way.along.last),
            _kind(here.kind),
            ?_surface(here.surface),
            if (here.slope.abs() >= 1)
              w('{n}% {up}', {'n': here.slope.abs().round(), 'up': here.slope > 0 ? w('up') : w('down')}),
            if (here.limit > 0 && !bike && way.travel != Travel.walk) '${m.speed(here.limit / 3.6)} ${m.speedWord}',
          ].join(', ');
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _profile.isEmpty ? w('Along the way') : w('Height'),
                  style: YfType.strong.copyWith(color: p.ink),
                ),
              ),
              if (_profile.isNotEmpty)
                Text(
                  w('{up} up, {down} down', {'up': m.height(a.climb), 'down': m.height(a.descent)}),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
            ],
          ),
          if (_profile.isNotEmpty)
            SizedBox(
              height: 72,
              child: CustomPaint(
                painter: ClimbPainter(_profile, line: p.accent, at: _slid ? _at : null, dot: p.surface),
              ),
            )
          else
            Text(w('No heights are saved here.'), style: YfType.caption.copyWith(color: p.inkSoft)),
          Semantics(
            label: w('Slide along the way'),
            child: Slider(value: _at, onChanged: _slide, semanticFormatterCallback: (v) => m.way(v * way.along.last)),
          ),
          Text(text, style: YfType.caption.copyWith(color: p.inkSoft)),
          if (all > 0) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Row(
                spacing: 2,
                children: [
                  for (final (i, v) in metres.indexed)
                    if (v / all > 0.005)
                      Expanded(
                        flex: (v / all * 1000).round(),
                        child: ColoredBox(color: streetColours[i], child: const SizedBox(height: 10)),
                      ),
                ],
              ),
            ),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                for (final (i, v) in metres.indexed)
                  if (v / all > 0.02)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(PhFill.circle, size: 10, color: streetColours[i]),
                        Text(
                          '${[w('Main road'), w('Wide street'), w('Small street'), w('Path')][i]} ${(v / all * 100).round()}%',
                          style: YfType.caption.copyWith(color: p.inkSoft),
                        ),
                      ],
                    ),
              ],
            ),
          ],
          if (bike) ...[
            Text(w('Colours on the line'), style: YfType.strong.copyWith(color: p.ink)),
            YfChips<int>(
              inCard: true,
              value: _colours,
              choices: [
                YfChoice(0, w('None')),
                YfChoice(1, w('Steepness')),
                YfChoice(2, w('Surface')),
                YfChoice(3, w('Traffic')),
              ],
              onChanged: _paint,
            ),
            if (_colours > 0)
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  for (final (i, t) in [w('easy'), w('some work'), w('hard'), w('push')].indexed)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(PhFill.circle, size: 10, color: hardColours[i]),
                        Text(t, style: YfType.caption.copyWith(color: p.inkSoft)),
                      ],
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// A line over a soft field of its colour.
class ClimbPainter extends CustomPainter {
  ClimbPainter(this.values, {required this.line, this.at, required this.dot});
  final List<double> values;
  final Color line, dot;
  final double? at;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final low = values.reduce(math.min), high = values.reduce(math.max);
    // A flat way looks flat: less than 20 m are not stretched over the whole picture.
    final span = math.max(high - low, 20.0);
    double y(double v) => size.height - 4 - (v - low) / span * (size.height - 10);
    double x(int i) => i / (values.length - 1) * size.width;
    final path = Path()..moveTo(0, y(values.first));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(x(i), y(values[i]));
    }
    final field = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas
      ..drawPath(field, Paint()..color = line.withValues(alpha: 0.16))
      ..drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round,
      );
    final t = at;
    if (t != null) {
      final f = t * (values.length - 1), i = f.floor().clamp(0, values.length - 2);
      final v = values[i] + (values[i + 1] - values[i]) * (f - i);
      final o = Offset(t * size.width, y(v));
      canvas
        ..drawCircle(o, 6.5, Paint()..color = dot)
        ..drawCircle(o, 4.5, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(ClimbPainter old) => old.values != values || old.at != at || old.line != line;
}
