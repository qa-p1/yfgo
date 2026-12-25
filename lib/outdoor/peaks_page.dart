import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/view.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/amounts.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import '../world/heights.dart';
import '../world/look_at.dart' show turned;

/// The skyline all around with the name of every summit, made on this device from the heights of the land.
class PeaksPage extends ConsumerStatefulWidget {
  const PeaksPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<PeaksPage> createState() => _PeaksPageState();
}

class _PeaksPageState extends ConsumerState<PeaksPage> with OnMap {
  late final MeNow _me = ref.read(meProvider.notifier);
  late final Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  final _run = Latest();
  double _far = 60000, _way = 0, _eye = 0;
  bool _hand = false;
  double _loaded = 0;
  List<(double, double)> _edge = const [];
  List<YfPeakSeen> _peaks = const [];
  Map<int, Spot> _spots = const {};
  AppFailure? _failure;
  bool _busy = true, _naming = false;

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
    final c = ref.read(meProvider).compass;
    _way = c >= 0 ? c : 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _run.stop();
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  @override
  List<String> get overlays => const ['lines', 'pins', 'dots'];

  @override
  void drawOnMap() {
    showSpots(hands, [for (final p in _peaks.take(14)) ?_spots[p.peak.id]]);
    hands.put(
      'lines',
      collection([
        lineOf([_at, goFrom(_at, _way - 32, _far)], const {'w': 2, 'o': 0.5}),
        lineOf([_at, goFrom(_at, _way + 32, _far)], const {'w': 2, 'o': 0.5}),
      ]),
    );
  }

  Future<void> _ask() async {
    setState(() {
      _busy = true;
      _failure = null;
      _loaded = 0;
    });
    try {
      final client = ref.read(clientProvider);
      final h = await ref.read(heightsProvider.future);
      if (!mounted) return;
      final near = placesAt(ref, _at, kinds: const ['peak'], within: _far, most: 1500);
      // The pieces of the ground all around, in the order in which they lie.
      final want = <(int, int, int), YfPieceId>{};
      for (var b = 0.0; b < 360; b += 7.5) {
        for (final p in await h.missing(line: [_at, goFrom(_at, b, _far)])) {
          want[(p.z, p.x, p.y)] = p;
        }
      }
      var done = 0;
      final all = want.values.toList();
      Object? bad;
      Future<void> some(int from) async {
        for (var i = from; i < all.length && mounted; i += 6) {
          try {
            final b = await loadHeight(client, all[i].z, all[i].x, all[i].y, why: Why.sky);
            if (b != null) await h.give(z: all[i].z, x: all[i].x, y: all[i].y, picture: b);
          } on Object catch (e) {
            bad = e;
          }
          done++;
          if (mounted && done % 6 == 0) setState(() => _loaded = done / all.length);
        }
      }

      await Future.wait([for (var i = 0; i < 6; i++) some(i)]);
      if (!mounted) return;
      final line = await _run((stop) => h.skyline(lon: _at.$1, lat: _at.$2, eye: 1.7, far: _far, stop: stop));
      if (line == null) {
        throw bad == null ? AppFailure('no-heights', w('The heights around here are not known.')) : AppFailure.of(bad!);
      }
      if (!mounted) return;
      setState(() {
        _edge = line.edge();
        _eye = line.eye();
        _peaks = const [];
        _busy = false;
        _naming = true;
      });
      final places = (await near.catchError((Object _) => const <YfNear>[]))
          .where((n) => n.place.name.isNotEmpty && realNature(n.place))
          .toList();
      final seen = await h.peaks(
        skyline: line,
        peaks: [
          for (final n in places)
            YfPeak(
              id: n.place.id,
              name: Spot.of(n.place).title,
              lon: n.place.lon,
              lat: n.place.lat,
              height: _heightOf(n.place),
              known: n.place.known,
            ),
        ],
        far: _far,
        apart: 3.2,
      );
      if (!mounted) return;
      setState(() {
        _peaks = seen;
        _spots = {for (final n in places) n.place.id: Spot.of(n.place)};
        _naming = false;
        // Without a compass it begins where most is seen.
        if (!_hand && ref.read(meProvider).compass < 0 && seen.isNotEmpty) _way = seen.first.angles.azimuth;
      });
      redraw();
      hands.fly(_at, zoom: _far > 40000 ? 9.4 : 10.6, pitch: 0);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) {
        setState(() {
          _failure = e;
          _busy = _naming = false;
        });
      }
    }
  }

  static double _heightOf(YfPlace p) =>
      double.tryParse(p.more.where((m) => m.$1 == 'ele').firstOrNull?.$2.replaceAll(RegExp('[^0-9.]'), '') ?? '') ?? 0;

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.compass), (_, c) {
      if (c < 0 || _hand || turned(_way, c).abs() < 0.4) return;
      setState(() => _way = (_way + turned(_way, c) * 0.35) % 360);
    });
    final p = context.yf, a = ref.watch(amountsProvider), has = ref.watch(meProvider.select((m) => m.compass >= 0));
    final ahead = [..._peaks]
      ..sort((x, y) => turned(_way, x.angles.azimuth).abs().compareTo(turned(_way, y.angles.azimuth).abs()));
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Every peak you see')),
          Text(
            _busy
                ? w('Loading the land around you, {n}%', {'n': (_loaded * 100).round()})
                : _failure != null
                ? _failure!.say
                : _naming
                ? w('Looking for the names …')
                : _peaks.isEmpty
                ? w('No named peak is seen from here.')
                : w('{peaks}, you stand {n} high', {
                    'peaks': wn(_peaks.length, 'one peak in sight', '{n} peaks in sight'),
                    'n': a.height(_eye),
                  }),
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (_busy) const RowsComing(rows: 3),
        if (_edge.isNotEmpty)
          Semantics(
            label: w('The skyline to the {wind}', {'wind': wind(_way)}),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => setState(() {
                _hand = true;
                _way = (_way - d.delta.dx * _Skyline.wide / math.max(1, context.size?.width ?? 390)) % 360;
              }),
              onHorizontalDragEnd: (_) => redraw(),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(YfRadii.card),
                child: SizedBox(
                  height: 230,
                  width: double.infinity,
                  child: CustomPaint(painter: _Skyline(_edge, _peaks, _way, p, a)),
                ),
              ),
            ),
          ),
        if (_edge.isNotEmpty && _hand && has)
          YfQuietButton(
            label: w('Follow the phone'),
            icon: Ph.compass,
            onPage: true,
            onTap: () => setState(() => _hand = false),
          ),
        if (_edge.isNotEmpty)
          YfChips<double>(
            value: _far,
            choices: [
              for (final k in const [30000.0, 60000.0, 120000.0]) YfChoice(k, w('Within {way}', {'way': a.within(k)})),
            ],
            onChanged: (x) {
              _far = x;
              _ask();
            },
          ),
        if (_peaks.isNotEmpty)
          YfCard.rows([
            for (final s in ahead.take(14))
              YfRow(
                icon: Ph.mountains,
                title: s.peak.name,
                detail: [
                  if (s.peak.height > 0) a.height(s.peak.height),
                  a.way(s.metres),
                  wind(s.angles.azimuth),
                ].join(', '),
                onTap: () {
                  setState(() {
                    _hand = true;
                    _way = s.angles.azimuth;
                  });
                  if (_spots[s.peak.id] case final Spot x) context.push('/place', extra: x);
                },
              ),
          ]),
        if (_failure != null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _ask),
      ],
    );
  }
}

/// A part of the skyline: 64 degrees, as wide as the eyes look.
class _Skyline extends CustomPainter {
  const _Skyline(this.edge, this.peaks, this.way, this.p, this.a);
  static const wide = 64.0;
  final List<(double, double)> edge;
  final List<YfPeakSeen> peaks;
  final double way;
  final YfPalette p;
  final Amounts a;

  @override
  void paint(Canvas c, Size s) {
    c.drawRect(Offset.zero & s, Paint()..color = p.raised);
    // The highest of what is in sight stands at the same height, so flat land is not a line at the bottom.
    var top = 2.0;
    final step = 360 / edge.length;
    for (var d = -wide / 2; d <= wide / 2; d += step) {
      top = math.max(top, edge[((way + d) / step).round() % edge.length].$1);
    }
    final low = -math.max(1.0, top * 0.25), ground = s.height - 8, up = (s.height * 0.52) / (top - low);
    double y(double angle) => ground - (angle - low) * up;
    double x(double beside) => s.width / 2 + beside * s.width / wide;
    // Layers: what is far is pale.
    for (final (from, alpha) in const [(25000.0, 0.25), (8000.0, 0.5), (0.0, 1.0)]) {
      final path = Path()..moveTo(0, s.height);
      for (var d = -wide / 2 - step; d <= wide / 2 + step; d += step) {
        final (angle, metres) = edge[((way + d) / step).round() % edge.length];
        path.lineTo(x(d), metres >= from ? y(angle) : s.height);
      }
      path
        ..lineTo(s.width, s.height)
        ..close();
      c.drawPath(path, Paint()..color = Color.lerp(p.raised, p.inkSoft, alpha * 0.6)!);
    }
    final taken = <Rect>[];
    for (final k in peaks) {
      final d = turned(way, k.angles.azimuth);
      if (d.abs() > wide / 2) continue;
      final at = Offset(x(d), y(k.angles.height));
      final t = TextPainter(
        text: TextSpan(
          text: k.peak.name,
          style: YfType.small.copyWith(color: p.ink),
          children: [
            TextSpan(
              text: '\n${k.peak.height > 0 ? '${a.height(k.peak.height)}, ' : ''}${a.way(k.metres)}',
              style: YfType.small.copyWith(color: p.inkSoft, fontSize: 10),
            ),
          ],
        ),
        textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: 110);
      // Up to three rows of names, then the less known ones are left out.
      Rect? box;
      for (var row = 0; row < 3 && box == null; row++) {
        final r = Rect.fromLTWH(
          (at.dx - t.width / 2).clamp(2, s.width - t.width - 2),
          6 + row * (t.height + 3),
          t.width,
          t.height,
        );
        if (r.bottom < at.dy - 4 && !taken.any((o) => o.inflate(3).overlaps(r))) box = r;
      }
      if (box != null) {
        taken.add(box);
        c.drawLine(Offset(at.dx, box.bottom + 1), at, Paint()..color = p.inkSoft);
        t.paint(c, box.topLeft);
      }
      c.drawCircle(at, 2.5, Paint()..color = p.ink);
      t.dispose();
    }
  }

  @override
  bool shouldRepaint(_Skyline o) => o.way != way || o.peaks != peaks || o.edge != edge || o.p != p;
}
