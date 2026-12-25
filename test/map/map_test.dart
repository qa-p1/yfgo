import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:yfgo/core/png.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/words/words.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/kinds.dart';
import 'package:yfgo/map/layers/air.dart';
import 'package:yfgo/map/layers/all.dart';
import 'package:yfgo/map/layers/old_maps.dart';
import 'package:yfgo/map/layers/rain.dart';
import 'package:yfgo/map/looks/kind_colours.dart';
import 'package:yfgo/map/looks/look.dart';
import 'package:yfgo/map/lost.dart';
import 'package:yfgo/map/steady.dart';
import 'package:yfgo/map/scale_bar.dart';
import 'package:yfgo/map/style.dart';
import 'package:yfgo/world/buildings.dart';
import 'package:yfgo/world/known.dart';
import 'package:yfgo/world/layers.dart';

import '../app.dart' show coreLibrary;

double _light(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double contrast(Color a, Color b) {
  final x = _light(a) + 0.05, y = _light(b) + 0.05;
  return x > y ? x / y : y / x;
}

/// How eyes without one kind of cone see a colour (Viénot, Brettel and Mollon), in linear light.
Color seenBy(String kind, Color c) {
  double on(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  double off(double v) {
    final x = v.clamp(0.0, 1.0);
    return x <= 0.0031308 ? x * 12.92 : 1.055 * math.pow(x, 1 / 2.4) - 0.055;
  }

  final m = switch (kind) {
    'red' => const [0.11238, 0.88762, 0.0, 0.11238, 0.88762, 0.0, 0.00401, -0.00401, 1.0],
    'green' => const [0.29275, 0.70725, 0.0, 0.29275, 0.70725, 0.0, -0.02234, 0.02234, 1.0],
    _ => const [1.0, 0.14461, -0.14461, 0.0, 0.85924, 0.14076, 0.0, 0.85924, 0.14076],
  };
  final (r, g, b) = (on(c.r), on(c.g), on(c.b));
  double row(int i) => off(m[i] * r + m[i + 1] * g + m[i + 2] * b);
  return Color.from(alpha: 1, red: row(0), green: row(3), blue: row(6));
}

double apart(Color a, Color b) =>
    math.sqrt(math.pow(a.r - b.r, 2) + math.pow(a.g - b.g, 2) + math.pow(a.b - b.b, 2)) * 255;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Core.open(library: coreLibrary);
    await Kinds.open();
  });

  StyleWish wish(Look l, {String language = 'en', Names names = Names.mine, bool eyes = false, double words = 1}) =>
      StyleWish(
        look: l,
        accent: '#0a78b5',
        words: words,
        names: names,
        language: language,
        local: names == Names.mine ? '' : 'hi',
        three: true,
        cycle: true,
        houses: true,
        borders: true,
        terrain: true,
        hide: const ['noise'],
        colourBlind: eyes,
      );

  test('an old map has none of the shops of today, and keeps every layer that others lie under', () {
    List<Map<String, Object?>> of(bool old) =>
        ((jsonDecode(mapStyle(StyleWish(look: Look.calm, accent: '#111111', old: old))) as Map)['layers'] as List)
            .cast<Map<String, Object?>>();
    final now = of(false), then = of(true);
    expect(then.map((l) => l['id']), now.map((l) => l['id']));
    bool seen(List<Map<String, Object?>> l, String id) =>
        (l.firstWhere((x) => x['id'] == id)['layout'] as Map?)?['visibility'] != 'none';
    for (final id in ['shops', 'known', 'places-of-interest', 'road-names']) {
      expect((seen(now, id), seen(then, id)), (true, false), reason: id);
    }
    expect(seen(then, 'area-names'), isTrue);
  });

  test('all looks are styles that the engine takes, also with every wish on', () {
    for (final l in Look.all) {
      for (final names in Names.values) {
        final s = mapStyle(wish(l, names: names, eyes: true, words: 2));
        final j = jsonDecode(s) as Map<String, Object?>;
        expect(j['version'], 8, reason: l.name);
        final layers = (j['layers']! as List).cast<Map<String, Object?>>(), sources = j['sources']! as Map;
        final ids = [for (final x in layers) x['id']];
        expect(ids.toSet().length, ids.length, reason: '${l.name}: every layer has its own name');
        for (final x in layers) {
          expect(x['type'] == 'background' || sources.containsKey(x['source']), isTrue, reason: '${x['id']}');
          expect(() => ml.StyleLayer.fromJson({...x}), returnsNormally, reason: '${l.name} ${x['id']}');
        }
        for (final o in overlays) {
          expect(sources.containsKey(o), isTrue, reason: 'pages draw on "$o" in every look');
        }
      }
    }
  });

  test('words on every look have a contrast of 4.5 or more', () {
    for (final l in Look.all) {
      expect(contrast(colourOf(l.text), colourOf(l.halo)), greaterThanOrEqualTo(4.5), reason: '${l.name}: names');
      expect(contrast(colourOf(l.waterText), colourOf(l.halo)), greaterThanOrEqualTo(4.5), reason: '${l.name}: water');
      for (final k in Kinds.all) {
        final c = contrast(kindText(k.colour, dark: l.dark), colourOf(l.halo));
        expect(c, greaterThanOrEqualTo(4.5), reason: '${l.name}: ${k.id}');
      }
    }
  });

  test('three kinds of colour blindness keep the kinds of streets and lines apart', () {
    final j = mapStyle(wish(Look.of('Calm'), eyes: true));
    expect(j, contains('#0072B2'));
    for (final kind in const ['red', 'green', 'blue']) {
      final street = seenBy(kind, colourOf(Look.of('Calm').road));
      for (final c in const ['#0072B2', '#D55E00']) {
        expect(apart(seenBy(kind, colourOf(c)), street), greaterThan(60), reason: '$kind $c on a street');
      }
      expect(apart(seenBy(kind, colourOf('#0072B2')), seenBy(kind, colourOf('#D55E00'))), greaterThan(60));
    }
  });

  test('names are asked for in the language, with the local one below it when both are wanted', () {
    for (final l in const ['en', 'hi', 'pa', 'bn', 'ta', 'ar', 'ru', 'el', 'ja', 'zh', 'th', 'de']) {
      expect(mapStyle(wish(Look.of('Calm'), language: l)), contains('name:$l'), reason: l);
    }
    final both = mapStyle(wish(Look.of('Calm'), names: Names.both, language: 'de'));
    expect(both, allOf(contains('name:de'), contains('name:hi')));
    expect(localLanguage('IN', 'IN-DL'), 'hi');
    expect(localLanguage('IN', 'IN-TN'), 'ta');
    expect(localLanguage('IN', 'IN-WB'), 'bn');
    expect(localLanguage('JP', ''), '', reason: 'there the plain name is the local one');
  });

  test('known places come two steps of the zoom before the others', () {
    expect(knownFrom(11), greaterThan(knownFrom(13)));
    expect(knownFrom(13), greaterThan(knownFrom(15)));
  });

  test('every layer has valid parts and says when it needs the internet', () {
    final all = [...mapLayers, airLayer, oldMaps, ...worldLayers], ids = <String>{};
    for (final l in all) {
      expect(ids.add(l.id), isTrue, reason: 'twice: ${l.id}');
      for (final dark in const [true, false]) {
        for (final x in l.layers?.call(dark) ?? const <Map<String, Object?>>[]) {
          expect(() => ml.StyleLayer.fromJson({...x}..remove('below')), returnsNormally, reason: '${l.id} ${x['id']}');
        }
      }
      // The metro has the tracks of the saved map too: only its far view comes from somebody else.
      if (l.credit.isNotEmpty) expect(l.online, l.id != 'metro', reason: '${l.id} comes from somebody else');
    }
    expect(
      ids,
      containsAll(['cycle', 'trails', 'metro', 'rain', 'air', 'snow', 'sea', 'railways', 'borders', 'houses']),
    );
    for (final x in oldStyle(1947)) {
      expect(() => ml.StyleLayer.fromJson({...x}..remove('below')), returnsNormally, reason: '${x['id']}');
    }
  });

  test('the edge arrow stands at the edge and points to what is not seen', () {
    const free = Rect.fromLTWH(0, 0, 400, 600);
    expect(edgeArrow(free, const Offset(200, 100)), isNull);
    final right = edgeArrow(free, const Offset(5000, 300))!;
    expect(right.at, const Offset(370, 300));
    expect(right.turn, closeTo(math.pi / 2, 0.001));
    final up = edgeArrow(free, const Offset(200, -900))!;
    expect(up.at, const Offset(200, 30));
    expect(up.turn, closeTo(0, 0.001));
    final corner = edgeArrow(free, const Offset(-3000, 3400))!;
    expect(free.deflate(29).contains(corner.at), isTrue);
  });

  test('a point is found on the screen by the camera, over the line of 180 degrees too', () {
    final h = MapHands()..cam.value = const Cam((77.2, 28.6), 14);
    const m = Offset(200, 300);
    expect(screenOf(h, (77.2, 28.6), m), m);
    expect(screenOf(h, (77.3, 28.6), m)!.dx, greaterThan(400));
    expect(screenOf(h, (77.2, 28.7), m)!.dy, lessThan(0));
    h.cam.value = const Cam((77.2, 28.6), 14, bearing: 90);
    // Looking east, what lies east is ahead.
    final east = screenOf(h, (77.3, 28.6), m)!;
    expect(east.dy, lessThan(0));
    expect(east.dx, closeTo(200, 1));
    h.cam.value = const Cam((179.9, 0), 8);
    expect(screenOf(h, (-179.9, 0), m)!.dx, inInclusiveRange(200, 400));
    h.dispose();
  });

  test('the arrow does not shake while you stand and turns when you turn', () {
    final s = Steady(), r = math.Random(4);
    s.take(90);
    for (var i = 0; i < 200; i++) {
      expect(s.take(90 + (r.nextDouble() - 0.5) * 8), 90);
    }
    expect(s.take(200), 200, reason: 'a large turn at once');
    var v = 0.0;
    for (var i = 0; i < 12; i++) {
      v = s.take(230);
    }
    expect(v, closeTo(230, Steady.noise));
    final n = Steady()..take(355);
    expect(n.take(70), 70, reason: 'the shorter way over north');
  });

  test('the air is one soft picture: no spots, no edges between tiles, and no colour where nothing is known', () async {
    double of(Point p) => 50 + 30 * math.sin(p.$1 / 9) + 15 * math.cos(p.$2 / 7);
    final left = airPixels([for (final p in airPoints(4, 11, 6)) of(p)]);
    final right = airPixels([for (final p in airPoints(4, 12, 6)) of(p)]);
    int at(Uint8List l, int x, int y, int c) => l[(y * 128 + x) * 4 + c];
    for (var y = 0; y < 128; y += 9) {
      for (var c = 0; c < 3; c++) {
        expect((at(left, 127, y, c) - at(right, 0, y, c)).abs(), lessThan(14), reason: 'the edge at $y');
        for (var x = 1; x < 128; x++) {
          expect((at(left, x, y, c) - at(left, x - 1, y, c)).abs(), lessThan(14));
        }
      }
    }
    expect(airPixels(List.filled(49, null)).every((b) => b == 0), isTrue);
    // One number that is missing leaves no hole.
    expect(airPixels([null, ...List.filled(48, 30.0)]).indexed.every((b) => b.$1 % 4 != 3 || b.$2 == 255), isTrue);
    final picture = await decodeImageFromList(pngOf(left, 128));
    expect((picture.width, picture.height), (128, 128));
  });

  test('tiles that come at once ask together, and nothing twice', () async {
    final asked = <Point>[];
    var times = 0;
    final net = AirNet((l) async {
      times++;
      asked.addAll(l);
      return [for (final p in l) (p, 20, 1.0)];
    });
    await Future.wait([net.of(airPoints(3, 5, 3)), net.of(airPoints(3, 6, 3)), net.of(airPoints(3, 5, 4))]);
    expect(times, 1);
    expect(asked.toSet().length, asked.length);
    await net.of(airPoints(3, 5, 3));
    expect(times, 1);
  });

  test('the net for the air stays in place, is small, and its answer is read', () {
    final a = airPoints(5, 22, 13), deeper = airPoints(6, 44, 26);
    expect(a.length, 49);
    // Half of the points of the next zoom on each side are there already.
    expect(a.toSet().intersection(deeper.toSet()).length, greaterThanOrEqualTo(9));
    // Neighbours are painted from the same points at their edge, and the world is round.
    expect(airPoints(1, 0, 0).toSet(), containsAll([netPoint(1, 7, 1), netPoint(1, 5, 1)]));
    expect(netPoint(1, 8, 2), netPoint(1, 0, 2));
    for (final p in airPoints(0, 0, 0)) {
      expect(p.$1.abs() <= 180 && p.$2.abs() < 86, isTrue);
    }
    expect(airAddress([(77.2, 28.6)]).queryParameters['latitude'], '28.6');
    final one = readAir(
      {
        'current': {'european_aqi': 84, 'pm2_5': 61.2},
      },
      [(77.2, 28.6)],
    );
    expect(one.single, ((77.2, 28.6), 84, 61.2));
    expect(
      readAir(
        [
          {
            'current': {'european_aqi': null},
          },
          {
            'current': {'european_aqi': 12, 'pm2_5': 3},
          },
        ],
        [(1, 1), (2, 2)],
      ).single.$1,
      (2, 2),
    );
  });

  test('the rain pictures: past ones, the next half hour where given, and the newest first', () {
    final f = RainFrames.read({
      'host': 'https://tilecache.rainviewer.com',
      'radar': {
        'past': [
          {'time': 100, 'path': '/v2/radar/100'},
          {'time': 700, 'path': '/v2/radar/700'},
        ],
        'nowcast': [
          {'time': 1300, 'path': '/v2/radar/n'},
          {'time': 1, 'path': 'evil'},
        ],
      },
    });
    expect(f.frames.length, 3);
    expect('${f.at(1, 5, 2, 3)}', 'https://tilecache.rainviewer.com/v2/radar/700/256/5/2/3/2/1_1.png');
  });

  test('the pieces of a box: the middle first, not too many, and over the line of 180 degrees', () {
    final l = piecesIn((77.19, 28.61, 77.25, 28.66), 15, most: 9);
    expect(l.length, 9);
    expect(piecesIn((179.99, -0.02, -179.99, 0.02), 15).map((t) => t.$1).toSet().length, greaterThan(1));
    expect(piecesIn((-180, -85, 180, 85), 15, most: 30).length, 30);
  });

  test('the words of the map in other scripts go through', () {
    Words.set('en', const {});
    expect(latinReader('en'), isTrue);
    expect(latinReader('hi'), isFalse);
  });

  test('the scale is a round length that fits, in metres, feet and miles', () {
    expect(metresOfDot(0, 0), closeTo(78271.5, 0.1));
    expect(metresOfDot(60, 10), closeTo(78271.5 / 2 / 1024, 0.01));
    for (final (most, want) in [
      (96.0, 50.0),
      (100.0, 100.0),
      (219.0, 200.0),
      (1999.0, 1000.0),
      (0.7, 0.5),
      (0.0, 0.0),
    ]) {
      expect(roundLength(most), closeTo(want, 1e-9), reason: '$most');
    }
    expect(roundLength(100, unit: 0.3048) / 0.3048, closeTo(200, 1e-6));
    expect(roundLength(5000, unit: 1609.344) / 1609.344, closeTo(2, 1e-6));
    expect(roundLength(double.nan), 0);
  });
}
