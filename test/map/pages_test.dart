import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Slider;
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/map/chrome.dart';
import 'package:yfgo/map/layers/layer.dart';
import 'package:yfgo/map/layers/old_maps.dart';
import 'package:yfgo/map/tiles.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/tools/sun_page.dart';

import '../app.dart';

void main() {
  tearDown(() => Clock.now = DateTime.now);

  testWidgets('map-1, 5, 7, 8, 9: looks, names, words and layers are one tap and stay', (tester) async {
    final box = await pumpApp(tester, route: '/layers', size: const Size(1000, 3200));
    final s = box.read(settingsProvider.notifier);
    await until(tester, find.text('Paper'));
    await tester.tap(find.text('Paper'));
    await settle(tester, rounds: 3);
    expect(s.get(lookSetting), 'Paper');
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await settle(tester, rounds: 3);
    }

    await tap(find.text('Both'));
    expect(s.get(namesSetting), 'both');
    await tap(find.text('Marked trails'));
    expect(s.get(layersOn), ['trails']);
    expect(box.read(mapProvider).layers.map((l) => l['id']), contains('trails'));
    expect(box.read(layerCredits), ['Waymarked Trails']);
    s.put(lookSetting, 'Ink');
    await settle(tester, rounds: 3);
    expect(box.read(mapProvider).layers.map((l) => l['id']), contains('trails'), reason: 'a new look keeps it');
    await tap(find.text('Marked trails'));
    expect(box.read(mapProvider).layers, isEmpty);
    expect(box.read(mapProvider).sources, isEmpty, reason: 'no trace');
    await tap(find.text('Shops'));
    expect(s.get(hideSetting), ['shop']);
    await tap(find.text('Show all kinds again'));
    expect(s.get(hideSetting), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('map-12: a line between two maps, and the second one goes with the page', (tester) async {
    final box = await pumpApp(tester, route: '/map/compare');
    await until(tester, find.text('Compare two maps'));
    expect(MapChrome.under.value, isNotNull);
    await settle(tester);
    final h = find.bySemanticsLabel('The line between the two maps');
    final was = tester.getCenter(h).dx;
    await tester.drag(h, const Offset(-90, 0));
    await settle(tester, rounds: 2);
    expect(tester.getCenter(h).dx, lessThan(was - 60));
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(MapChrome.under.value, isNull);
    expect(box.read(mapProvider).cam.value, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('map-13: the year changes the map, and the old map leaves with the page', (tester) async {
    final box = await pumpApp(tester, route: '/map/time');
    await until(tester, find.text('Old maps'));
    await settle(tester);
    expect(box.read(layersProvider), contains('old'));
    await tester.tap(find.text('1858'));
    await settle(tester);
    expect(box.read(oldYear), 1858);
    expect('${box.read(mapProvider).layers.firstWhere((l) => l['id'] == 'old-streets')['filter']}', contains('1858'));
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(box.read(layersProvider), isNot(contains('old')));
    expect(box.read(mapProvider).layers, isEmpty);
  });

  testWidgets('map-3, sky-4: the hour moves the shade, and the day the sun', (tester) async {
    Clock.now = () => DateTime.utc(2026, 12, 24, 9, 30); // 15:00 in Delhi
    final box = await pumpApp(tester, route: '/sun');
    await until(tester, find.text('15:00'));
    expect(find.textContaining('from south west'), findsOneWidget);
    expect([
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data,
    ], contains(matches(r'^Up 07:1\d, down 17:3\d$')));
    final map = box.read(mapProvider);
    await untilTrue(tester, () => map.drawn.containsKey('shade'));
    final first = '${map.drawn['shade']}';
    expect(box.read(hourProvider), isTrue);
    await tester.drag(find.byType(Slider), const Offset(-60, 0));
    await untilTrue(tester, () => map.drawn.containsKey('shade') && '${map.drawn['shade']}' != first);
    await tester.tap(find.text('June'));
    await until(tester, find.textContaining('Up 05:2'));
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(map.drawn.containsKey('shade'), isFalse);
    expect(box.read(hourProvider), isNull);
  });

  test('the next day of a kind', () {
    final t = DateTime.utc(2026, 12, 24).millisecondsSinceEpoch ~/ 86400000;
    expect(nextDay(t, 12, 24), t);
    expect(nextDay(t, 12, 21), t + 362);
  });

  testWidgets('find-16: it says what lies in a direction, the nearest house first', (tester) async {
    await pumpApp(tester, route: '/point');
    await until(tester, find.textContaining('To the north, '));
    expect(find.textContaining('high'), findsOneWidget);
    expect(find.text('Nothing with a name there'), findsNothing);
    final before = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList();
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await settle(tester, rounds: 30);
    expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList(), isNot(before));
  });

  testWidgets('together-7: without a camera a pasted code opens the place', (tester) async {
    await pumpApp(tester, route: '/scan');
    await until(tester, find.text('Scan a code'));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (c) async => c.method == 'Clipboard.getData' ? {'text': 'geo:28.6129,77.2295?q=India Gate'} : null,
    );
    await tester.tap(find.text('Paste a link'));
    await settle(tester, rounds: 20);
    expect(find.text('Scan a code'), findsNothing);
    expect(find.textContaining('India Gate'), findsWidgets);
  });

  testWidgets('find-16 without a location asks for it, calmly', (tester) async {
    await pumpApp(tester, route: '/point', at: null);
    await until(tester, find.text('yfgo has to know where you are for this.'));
    expect(find.text('Use my location'), findsOneWidget);
  });

  testWidgets('every page of the map holds on the smallest phone with the largest words, and at the side', (
    tester,
  ) async {
    for (final (size, words) in const [(Size(320, 568), 1.6), (Size(1280, 820), 1.0)]) {
      for (final r in const ['/layers', '/map/compare', '/map/time', '/sun', '/point', '/sources', '/scan']) {
        await pumpApp(tester, route: r, size: size, words: words);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$r at $size');
        final list = find.byType(Scrollable);
        if (list.evaluate().isNotEmpty) await tester.drag(list.last, const Offset(0, -400), warnIfMissed: false);
        await settle(tester, rounds: 4);
        expect(tester.takeException(), isNull, reason: '$r at $size, below');
        await tester.pumpWidget(const SizedBox());
        await settle(tester, rounds: 2);
      }
    }
  });

  testWidgets('where nobody can give the map, it is said, and saved maps are one tap away', (tester) async {
    await pumpApp(tester);
    expect(find.textContaining('The map cannot be loaded here now'), findsNothing);
    MapTiles.missing.value = (0, 0, 0);
    addTearDown(() => MapTiles.missing.value = null);
    await settle(tester, rounds: 2);
    await tester.tap(find.textContaining('The map cannot be loaded here now'));
    await until(tester, find.text('Any place, any size.'));
  });

  testWidgets('map-14, 15: no permission is said calmly, and the arrow leads back', (tester) async {
    final box = await pumpApp(tester);
    final map = box.read(mapProvider);
    await map.fly((77.4, 28.6), zoom: 15);
    await settle(tester, rounds: 3);
    final a = find.bySemanticsLabel('Back to where you are');
    expect(a, findsOneWidget);
    expect(tester.getCenter(a).dx, lessThan(60), reason: 'you are in the west');
    await tester.tap(a);
    await settle(tester, rounds: 3);
    expect(map.middle.$1, closeTo(delhi.$1, 1e-6));
    expect(a, findsNothing);
    for (final no in NoHere.values) {
      if (no == NoHere.none) continue;
      expect(sayNoHere(no), isNotEmpty);
    }
    expect(YfChoice('a', 'b').value, 'a');
    // The weather of the start page may still wait for its turn.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
