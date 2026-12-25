import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:yfgo/core/light.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/tools/clock_page.dart';
import 'package:yfgo/tools/convert_page.dart';
import 'package:yfgo/tools/score_page.dart';
import 'package:yfgo/tools/flat_page.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app.dart';
import '../net.dart';

void main() {
  test('units turn into each other and back', () {
    expect(convert('Length', 5, 'mi', 'km'), closeTo(8.04672, 1e-9));
    expect(convert('Heat', 98.6, '°F', '°C'), closeTo(37, 1e-9));
    expect(convert('Heat', 0, 'K', '°F'), closeTo(-459.67, 1e-9));
    expect(convert('Area', 1, 'acre', 'm²'), closeTo(4046.856, 0.01));
    for (final MapEntry(:key, :value) in unitSorts.entries) {
      for (final a in value.keys) {
        for (final b in value.keys) {
          expect(convert(key, convert(key, 7, a, b), b, a), closeTo(7, 1e-6), reason: '$a $b');
        }
      }
    }
  });

  test('a good time to call is day at every place', () {
    const delhi = 19800, london = 0, york = -18000;
    expect(goodHours([delhi]), [for (var h = 8; h < 21; h++) h]);
    // 13:30 in Delhi is 8:00 in London.
    expect(goodHours([delhi, london]), [for (var h = 14; h < 21; h++) h]);
    expect(goodHours([delhi, york]), [19, 20]);
    expect(goodHours([delhi, york, 43200]), isEmpty);
  });

  test('the score counts what is near and what weighs', () {
    Need n(int weight, double? minutes) => Need('x', Ph.tree, weight, null, (minutes ?? 0) * 60);
    expect(scoreOf([n(3, 5), n(1, 5)]), 0, reason: 'nothing there');
    expect(scoreOf(const []), 0);
    expect(const Need('x', Ph.tree, 1, null, 0).part, 0);
  });

  test('SOS in light is three short, three long, three short', () {
    final l = <int>[];
    for (var i = 0; i < Light.sos.length;) {
      var k = i;
      while (k < Light.sos.length && Light.sos[k] == Light.sos[i]) {
        k++;
      }
      if (Light.sos[i] == 1) l.add(k - i);
      i = k;
    }
    expect(l, [1, 1, 1, 3, 3, 3, 1, 1, 1]);
  });

  testWidgets('tools-1: taps measure a way, an area and a corner', (t) async {
    final box = await pumpApp(t, route: '/measure', size: const Size(390, 1600), overrides: [FakeNet().override]);
    final hands = box.read(mapProvider);
    final a = goFrom(delhi, 90, 300), b = goFrom(a, 0, 400);
    for (final p in [delhi, a, b]) {
      expect(hands.onTap!(MapTap(p, Offset.zero)), isTrue);
    }
    await settle(t);
    expect(find.text('700 m'), findsOneWidget);
    expect(find.textContaining('The corner before it: 90°'), findsOneWidget);
    expect(find.textContaining('500 m'), findsOneWidget);
    await t.tap(find.text('Area'));
    await settle(t);
    expect(find.textContaining(RegExp(r'^(6(\.0)?|5\.9|6\.1) ha$')), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Take the last point away'));
    await settle(t);
    expect(find.text('One more point makes an area.'), findsOneWidget);
  });

  testWidgets('tools-2: every street that is reached is coloured, further with a bike', (t) async {
    final box = await pumpApp(t, route: '/reach', size: const Size(390, 1600), overrides: [FakeNet().override]);
    await until(t, find.textContaining('of streets'));
    int n() => ((box.read(mapProvider).drawn['reach']! as Map)['features'] as List).length;
    final foot = n();
    expect(foot, greaterThan(50));
    await t.tap(find.text('5 min'));
    await settle(t, rounds: 20);
    expect(n(), lessThan(foot));
  });

  testWidgets('tools-3: what a day needs around an address, with a score', (t) async {
    await pumpApp(t, route: '/score', size: const Size(390, 2400), overrides: [FakeNet().override]);
    await until(t, find.textContaining('of 100'));
    expect(find.textContaining('Something to eat:'), findsOneWidget);
    expect(find.textContaining('on foot'), findsWidgets);
  });

  testWidgets('tools-4: only streets that have all wishes stay', (t) async {
    await pumpApp(t, route: '/flat', size: const Size(390, 1800), overrides: [FakeNet().override]);
    await until(t, find.textContaining('of streets fit'));
    expect(find.byType(FlatPage), findsOneWidget);
    for (final x in ['A food shop', 'Cafes', 'A metro or train']) {
      await t.tap(find.text(x));
      await settle(t, rounds: 20);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('tools-5, 6: a country moves in its real size, and a tunnel ends in the sea', (t) async {
    final box = await pumpApp(t, route: '/size', size: const Size(390, 1600), overrides: [FakeNet().override]);
    await until(t, find.textContaining('India, 3'));
    box.read(mapProvider).onTap!(const MapTap((10, 60), Offset.zero));
    await settle(t);
    expect(box.read(mapProvider).drawn['area'], isNotNull);
    await t.enterText(find.byType(TextField), 'Greenl');
    await until(t, find.textContaining('Greenland'));
  });

  testWidgets('tools-12: the words of a sign are there to read, to copy and to find', (t) async {
    await pumpApp(t, route: '/sign', extra: 'Ausfahrt freihalten', overrides: [FakeNet().override]);
    await until(t, find.text('Ausfahrt freihalten'));
    expect(find.text('Find it on the map'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
  });

  testWidgets('every tool opens on the smallest phone with large words, and wide', (t) async {
    for (final (size, words) in const [(Size(320, 568), 1.6), (Size(1280, 820), 1.0)]) {
      for (final r in [
        '/measure',
        '/reach',
        '/score',
        '/flat',
        '/compass',
        '/clock',
        '/size',
        '/other',
        '/convert',
        '/count',
        '/sign',
      ]) {
        await pumpApp(
          t,
          route: r,
          size: size,
          words: words,
          overrides: [FakeNet().override],
          extra: r == '/clock' ? const Spot(at: (-0.12, 51.5), name: 'London') : null,
        );
        await settle(t);
        expect(t.takeException(), isNull, reason: '$r $size');
        await t.pumpWidget(const SizedBox());
      }
    }
  });
}
