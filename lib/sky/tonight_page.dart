import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/weather.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';

/// How bright the lights of the ground are at a point, 0 to 255, from one picture of the earth at night. Null when unknown.
final nightLightProvider = FutureProvider.autoDispose.family<double?, Point>((ref, at) async {
  const z = 8;
  final n = 1 << z, x = (at.$1 + 180) / 360 * n, r = at.$2 * math.pi / 180;
  final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
  if (y < 0 || y >= n) return null;
  final a = await ref
      .read(clientProvider)
      .get(
        Uri.https(
          'gibs.earthdata.nasa.gov',
          '/wmts/epsg3857/best/VIIRS_Black_Marble/default/2016-01-01/GoogleMapsCompatible_Level8/$z/${y.floor()}/${x.floor()}.png',
        ),
        why: Why.sky,
        keep: const Duration(days: 90),
      );
  if (a.status != 200) return null;
  final codec = await ui.instantiateImageCodec(a.bytes), image = (await codec.getNextFrame()).image;
  final b = await image.toByteData();
  final wide = image.width, high = image.height;
  image.dispose();
  codec.dispose();
  if (b == null) return null;
  final px = ((x - x.floor()) * wide).floor(), py = ((y - y.floor()) * high).floor();
  var sum = 0.0, many = 0;
  for (var j = py - 2; j <= py + 2; j++) {
    for (var i = px - 2; i <= px + 2; i++) {
      if (i < 0 || j < 0 || i >= wide || j >= high) continue;
      final o = (j * wide + i) * 4;
      sum += (b.getUint8(o) + b.getUint8(o + 1) + b.getUint8(o + 2)) / 3;
      many++;
    }
  }
  return many == 0 ? null : sum / many;
}, retry: (_, _) => null);

/// How dark it gets there, in words.
String darkSays(double light) => light > 180
    ? w('The sky of a big city. Only the brightest stars are seen.')
    : light > 110
    ? w('A bright sky. The stars of the big constellations are seen.')
    : light > 55
    ? w('The sky of a small town. Many stars, no Milky Way.')
    : light > 28
    ? w('A dark country sky. The Milky Way is faint.')
    : w('A very dark sky. The Milky Way is clear.');

/// Chance of northern or southern lights in percent, over the whole earth, one number for each degree.
final auroraProvider = FutureProvider.autoDispose<Map<(int, int), int>>((ref) async {
  final a = await ref
      .read(clientProvider)
      .get(
        Uri.https('services.swpc.noaa.gov', '/json/ovation_aurora_latest.json'),
        why: Why.sky,
        keep: const Duration(minutes: 25),
      );
  return a.status == 200 ? readAurora(a.json) : const {};
}, retry: (_, _) => null);

Map<(int, int), int> readAurora(Object? json) => {
  if (json is Map && json['coordinates'] is List)
    for (final c in (json['coordinates'] as List).whereType<List<Object?>>())
      if (c.length > 2 && (c[2]! as num) > 2)
        (((c[0]! as num).toInt() + 180) % 360 - 180, (c[1]! as num).toInt()): (c[2]! as num).toInt(),
};

/// The best chance within some 300 km, since light so high up is seen from far.
int auroraAt(Map<(int, int), int> all, Point at) {
  var best = 0;
  for (var y = -3; y <= 3; y++) {
    for (var x = -4; x <= 4; x++) {
      final v = all[((at.$1.round() + x + 180) % 360 - 180, at.$2.round() + y)] ?? 0;
      best = math.max(best, v);
    }
  }
  return best;
}

/// What is up tonight: stars, planets, the moon, how dark it gets, and the chance of northern lights.
class TonightPage extends ConsumerStatefulWidget {
  const TonightPage({super.key});
  @override
  ConsumerState<TonightPage> createState() => _TonightPageState();
}

class _TonightPageState extends ConsumerState<TonightPage> with OnMap {
  late final Point _at = ref.read(meProvider).at ?? hands.middle;
  late final YfZone _zone = yfZone(lon: _at.$1, lat: _at.$2, when: Clock.unix);
  late final int _dusk = _begin();
  late double _hour = math.max(0, (Clock.unix - _dusk) / 3600).clamp(0, 11).toDouble();
  YfLight? _light;
  bool _aurora = false;

  /// When it is dark enough: tonight, or the night that runs.
  int _begin() {
    final day = (Clock.unix + _zone.offset) ~/ 86400;
    for (final d in [day - 1, day]) {
      final s = yfSunDay(lon: _at.$1, lat: _at.$2, date: d), next = yfSunDay(lon: _at.$1, lat: _at.$2, date: d + 1);
      if (s.dusk != null && next.dawn != null && Clock.unix < next.dawn!) return s.dusk!;
    }
    return day * 86400 + 21 * 3600 - _zone.offset;
  }

  int get _when => _dusk + (_hour * 3600).round();

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    final all = _aurora ? ref.read(auroraProvider).value ?? const <(int, int), int>{} : const <(int, int), int>{};
    hands.put(
      'area',
      collection([
        for (final MapEntry(key: (x, y), :value) in all.entries)
          if (value >= 5 && x.isEven && y.isEven)
            shapeOf(
              [
                [
                  (x.toDouble(), y.toDouble()),
                  (x + 2.0, y.toDouble()),
                  (x + 2.0, y + 2.0),
                  (x.toDouble(), y + 2.0),
                  (x.toDouble(), y.toDouble()),
                ],
              ],
              {'o': (value / 60).clamp(0.08, 0.8)},
            ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider);
    ref.listen(auroraProvider, (_, _) => redraw());
    final lights = yfTonight(lon: _at.$1, lat: _at.$2, when: _when);
    final moon = yfMoon(lon: _at.$1, lat: _at.$2, when: _when), sun = yfSun(lon: _at.$1, lat: _at.$2, when: _when);
    final sky = ref.watch(weatherProvider(weatherAt(_at))).value?.at(_when);
    final dark = ref.watch(nightLightProvider(_at)).value;
    final chance = auroraAt(ref.watch(auroraProvider).value ?? const {}, _at);
    final up = [
      for (final l in lights)
        if (l.angles.height > 5) l,
    ];
    final planets = up.where((l) => l.sort == YfLightSort.planet).toList();
    final open = _light == null
        ? null
        : up.where((l) => l.name == _light!.name && l.group == _light!.group).firstOrNull;
    String where(YfAngles x) => w('{wind}, {n}° high', {'wind': wind(x.azimuth), 'n': x.height.round()});
    return MapPage(
      head: PageTop(w('The sky tonight')),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: LayoutBuilder(
                      builder: (context, box) => GestureDetector(
                        onTapUp: (t) {
                          YfLight? best;
                          var far = 34.0;
                          for (final l in up) {
                            final d = (_Dome.place(l.angles, box.biggest) - t.localPosition).distance;
                            if (d < far) {
                              far = d;
                              best = l;
                            }
                          }
                          setState(() => _light = best);
                        },
                        child: Semantics(
                          label: w('The sky as a circle, the horizon at its edge'),
                          child: CustomPaint(
                            painter: _Dome(up, moon, open, p, [w('north'), w('east'), w('south'), w('west')]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                open == null
                    ? w('Tap a star. Hold the circle over your head, with north to the north.')
                    : '${open.name}${open.group.isEmpty ? '' : ', ${open.group}'}: ${where(open.angles)}',
                style: YfType.body.copyWith(color: open == null ? p.inkSoft : p.ink),
                textAlign: TextAlign.center,
              ),
              Row(
                children: [
                  Text(
                    a.hour(_when, zone: _zone.offset),
                    style: YfType.numberSmall.copyWith(color: p.ink),
                  ),
                  Expanded(
                    child: Slider(
                      value: _hour,
                      max: 11,
                      divisions: 44,
                      label: a.hour(_when, zone: _zone.offset),
                      onChanged: (x) => setState(() => _hour = x),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        YfCard.rows([
          YfRow(
            icon: Ph.moon,
            title: w('{n}% of the moon is lit', {'n': (moon.lit * 100).round()}),
            detail: moon.angles.height > 0 ? where(moon.angles) : w('It is under the horizon at this hour'),
            trailing: const SizedBox.shrink(),
          ),
          if (planets.isNotEmpty)
            YfRow(
              icon: Ph.planet,
              title: planets.map((l) => l.name).join(', '),
              detail: planets.map((l) => wind(l.angles.azimuth)).toSet().join(', '),
              trailing: const SizedBox.shrink(),
            ),
          if (dark != null)
            YfRow(
              icon: Ph.lightbulb,
              title: darkSays(dark),
              detail: w('By the lights of the ground, seen from space'),
              trailing: const SizedBox.shrink(),
            ),
          if (sky?.clouds case final c?)
            YfRow(
              icon: Ph.cloud,
              title: c < 25
                  ? w('Clear at this hour')
                  : c < 70
                  ? w('Some clouds at this hour')
                  : w('Clouds hide the sky at this hour'),
              detail: w('{n}% covered', {'n': c.round()}),
              trailing: const SizedBox.shrink(),
            ),
          if (sun.height > -12)
            YfRow(icon: Ph.sunHorizon, title: w('It is not dark yet at this hour'), trailing: const SizedBox.shrink()),
        ]),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.sparkle,
            title: w('Northern lights on the map'),
            detail: chance >= 5
                ? w('{n}% chance within sight of here in the next hour', {'n': chance})
                : w('None to be seen from here now'),
            value: _aurora,
            onChanged: (x) {
              setState(() => _aurora = x);
              redraw();
              if (x) hands.fly((_at.$1, _at.$2 >= 0 ? 66 : -66), zoom: 1.8, pitch: 0);
            },
          ),
        ]),
        Text(
          w('Lights of the ground by NASA, northern lights by NOAA.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

/// The sky as one looks up: the zenith in the middle, the horizon at the edge, east at the left as it is above the head.
class _Dome extends CustomPainter {
  _Dome(this.lights, this.moon, this.open, this.p, this.winds);
  final List<YfLight> lights;
  final YfMoon moon;
  final YfLight? open;
  final YfPalette p;
  final List<String> winds;

  static Offset place(YfAngles a, Size s) {
    final r = s.shortestSide / 2 - 20, d = (90 - a.height) / 90 * r, t = a.azimuth * math.pi / 180;
    return s.center(Offset.zero) + Offset(-math.sin(t) * d, -math.cos(t) * d);
  }

  void _say(Canvas c, String s, Offset at, Color ink, double size, {bool under = false}) {
    final t = TextPainter(
      text: TextSpan(
        text: s,
        style: YfType.small.copyWith(color: ink, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t
      ..paint(c, at - Offset(t.width / 2, under ? -5 : t.height / 2))
      ..dispose();
  }

  @override
  void paint(Canvas c, Size s) {
    final m = s.center(Offset.zero), r = s.shortestSide / 2 - 20;
    final soft = p.inkSoft.withValues(alpha: 0.25);
    c.drawCircle(m, r, Paint()..color = p.raised);
    for (final k in [1 / 3, 2 / 3, 1.0]) {
      c.drawCircle(
        m,
        r * k,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = soft,
      );
    }
    for (final (i, word) in winds.indexed) {
      final t = i * math.pi / 2;
      _say(c, word, m + Offset(-math.sin(t), -math.cos(t)) * (r + 10), p.inkSoft, 11);
    }
    final named = <Rect>[];
    for (final l in [...lights]..sort((a, b) => a.magnitude.compareTo(b.magnitude))) {
      final at = place(l.angles, s), planet = l.sort == YfLightSort.planet;
      if (l.sort == YfLightSort.moon) continue;
      final size = (3.6 - l.magnitude).clamp(1.0, 5.0) * (planet ? 1.1 : 0.8);
      c.drawCircle(at, size, Paint()..color = planet ? p.warn : p.ink);
      if (identical(l, open) || (open != null && l.name == open!.name)) {
        c.drawCircle(
          at,
          size + 6,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = p.accent,
        );
      }
      final box = Rect.fromCenter(center: at + const Offset(0, 12), width: l.name.length * 6.5, height: 14);
      if (l.name.isNotEmpty && l.magnitude < 1.7 && !named.any((b) => b.overlaps(box))) {
        named.add(box);
        _say(c, l.name, at, p.inkSoft, 10, under: true);
      }
    }
    if (moon.angles.height > 0) {
      final at = place(moon.angles, s);
      c
        ..drawCircle(at, 9, Paint()..color = p.raised)
        ..drawArc(Rect.fromCircle(center: at, radius: 9), 0, 2 * math.pi * moon.lit, true, Paint()..color = p.ink);
    }
  }

  @override
  bool shouldRepaint(_Dome o) => true;
}
