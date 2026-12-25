import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/light.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../world/heights.dart';

/// A real compass, a spirit level, the height, and a torch.
class CompassPage extends ConsumerStatefulWidget {
  const CompassPage({super.key});
  @override
  ConsumerState<CompassPage> createState() => _CompassPageState();
}

class _CompassPageState extends ConsumerState<CompassPage> {
  StreamSubscription<AccelerometerEvent>? _tilts;
  StreamSubscription<BarometerEvent>? _presses;
  final ValueNotifier<Offset?> _tilt = ValueNotifier(null);
  double? _press;

  /// Hectopascal at the sea, set right by the height that the map has here.
  double? _sea;
  late final MeNow _me = ref.read(meProvider.notifier);

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
    if (!Platform.isAndroid && !Platform.isIOS) return;
    void none(Object e) => Log.say('compass', '${e.runtimeType}');
    _tilts = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
      // Degrees from flat to the right and to the top, softened.
      final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
      if (g < 5) return;
      final now = Offset(math.asin((e.x / g).clamp(-1, 1)), math.asin((e.y / g).clamp(-1, 1))) * (180 / math.pi);
      final old = _tilt.value;
      _tilt.value = old == null ? now : old + (now - old) * 0.2;
    }, onError: none);
    _presses = barometerEventStream().listen((e) {
      final p = _press;
      if (p != null && (e.pressure - p).abs() < 0.03) return;
      if (mounted) setState(() => _press = e.pressure);
    }, onError: none);
  }

  @override
  void dispose() {
    _tilts?.cancel();
    _presses?.cancel();
    Light.off();
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider), way = me.compass;
    final ground = me.at == null ? null : ref.watch(heightAtProvider(_near(me.at!))).value;
    if (_press != null && _sea == null && ground != null) _sea = _press! / math.pow(1 - ground / 44330, 5.255);
    final byAir = _press == null || _sea == null ? null : 44330 * (1 - math.pow(_press! / _sea!, 1 / 5.255).toDouble());
    return MapPage(
      head: PageTop(w('Compass and level')),
      children: [
        if (way < 0)
          Text(
            w('This device has no compass. The needle needs a phone.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          )
        else ...[
          Center(
            child: Column(
              children: [
                Text('${way.round() % 360}°', style: YfType.headline.copyWith(color: p.ink, fontSize: 46, height: 1.1)),
                Text(large(wind(way)), style: YfType.strong.copyWith(color: p.inkSoft)),
              ],
            ),
          ),
          Center(
            child: SizedBox.square(
              dimension: 270,
              child: RepaintBoundary(
                child: CustomPaint(painter: _Dial(way, p.ink, p.inkSoft, p.line, p.surface, p.accent)),
              ),
            ),
          ),
          if (me.compassLost)
            Text(
              w('The arrow is not sure where you look. Move the phone in an eight once or twice.'),
              style: YfType.body.copyWith(color: p.warn),
            ),
        ],
        ValueListenableBuilder(
          valueListenable: _tilt,
          builder: (context, t, _) => t == null
              ? const SizedBox.shrink()
              : YfCard(
                  child: Row(
                    spacing: 16,
                    children: [
                      SizedBox.square(
                        dimension: 92,
                        child: CustomPaint(painter: _Bubble(t, p.line, p.raised, p.ink, p.accent)),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 3,
                          children: [
                            Text(
                              t.distance < 0.6 ? w('Level') : '${t.distance.toStringAsFixed(1)}°',
                              style: YfType.heading.copyWith(color: p.ink),
                            ),
                            Text(
                              w('Lay the phone flat. The bubble goes to the higher side.'),
                              style: YfType.caption.copyWith(color: p.inkSoft),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        if (byAir != null || me.here?.height != null || ground != null)
          YfCard.rows([
            if (byAir != null)
              YfRow(
                icon: Ph.gauge,
                title: w('{n} by the air pressure', {'n': a.height(byAir)}),
                detail: w('{n} hPa. Steadier than the position, good for stairs and hills.', {
                  'n': _press!.toStringAsFixed(1),
                }),
                trailing: const SizedBox.shrink(),
              ),
            if (me.here?.height case final h?)
              YfRow(
                icon: Ph.gpsFix,
                title: w('{n} by satellite', {'n': a.height(h)}),
                trailing: const SizedBox.shrink(),
              ),
            if (ground != null)
              YfRow(
                icon: Ph.mountains,
                title: w('{n} by the map', {'n': a.height(ground)}),
                detail: w('The height of the ground here'),
                trailing: const SizedBox.shrink(),
              ),
          ]),
        if (Light.can) const LightRow(),
      ],
    );
  }
}

/// The height is asked for once in some ten metres.
Point _near(Point p) => ((p.$1 * 5000).round() / 5000, (p.$2 * 5000).round() / 5000);

class _Dial extends CustomPainter {
  const _Dial(this.way, this.ink, this.soft, this.line, this.ground, this.accent);
  final double way;
  final Color ink, soft, line, ground, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.shortestSide / 2;
    canvas
      ..drawCircle(c, r, Paint()..color = ground)
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(-way * math.pi / 180);
    final names = {0: w('N'), 90: w('E'), 180: w('S'), 270: w('W')};
    for (var d = 0; d < 360; d += 5) {
      final big = d % 30 == 0;
      canvas
        ..save()
        ..rotate(d * math.pi / 180)
        ..drawLine(
          Offset(0, -r + 10),
          Offset(0, -r + (big ? 24 : 17)),
          Paint()
            ..color = big ? ink : line
            ..strokeWidth = big ? 2.4 : 1.6
            ..strokeCap = StrokeCap.round,
        );
      if (big) {
        final t = TextPainter(
          text: TextSpan(
            text: names[d] ?? '$d',
            style: names[d] == null
                ? YfType.small.copyWith(color: soft)
                : YfType.heading.copyWith(color: d == 0 ? accent : ink, fontSize: 22),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        canvas.translate(0, -r + 44);
        canvas.rotate((way - d) * math.pi / 180);
        t.paint(canvas, Offset(-t.width / 2, -t.height / 2));
      }
      canvas.restore();
    }
    canvas.restore();
    // Where the phone points.
    canvas.drawPath(
      Path()
        ..moveTo(c.dx, 2)
        ..lineTo(c.dx - 9, -12)
        ..lineTo(c.dx + 9, -12)
        ..close(),
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(_Dial o) => o.way != way || o.ink != ink || o.ground != ground;
}

class _Bubble extends CustomPainter {
  const _Bubble(this.tilt, this.line, this.ground, this.ink, this.good);
  final Offset tilt;
  final Color line, ground, ink, good;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.shortestSide / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = line;
    canvas
      ..drawCircle(c, r, Paint()..color = ground)
      ..drawCircle(c, r * 0.3, ring);
    // The bubble rises to the higher side. Ten degrees are the edge.
    var o = Offset(tilt.dx, -tilt.dy) / 10;
    if (o.distance > 1) o = o / o.distance;
    canvas.drawCircle(c + o * (r - 13), 12, Paint()..color = tilt.distance < 0.6 ? good : ink);
  }

  @override
  bool shouldRepaint(_Bubble o) => o.tilt != tilt || o.ink != ink;
}
