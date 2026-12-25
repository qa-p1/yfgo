import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/map/layers/layer.dart';
import 'package:yfgo/outdoor/sea_page.dart';

import '../app.dart';
import '../net.dart';

void main() {
  final now = Clock.unix ~/ 3600 * 3600;
  Map<String, Object> sea() => {
    'hourly': {
      'time': [for (var h = -2; h < 60; h++) now + h * 3600],
      'wave_height': [for (var h = 0; h < 62; h++) 1.2],
      'wave_direction': [for (var h = 0; h < 62; h++) 270],
      'wave_period': [for (var h = 0; h < 62; h++) 8.4],
      'sea_surface_temperature': [for (var h = 0; h < 62; h++) 27.5],
      // Half a day and 25 minutes, as the moon makes it.
      'sea_level_height_msl': [for (var h = -2; h < 60; h++) 1.5 * math.cos((h - 3.3) * 2 * math.pi / 12.42)],
    },
  };

  test('outdoor-7: high and low water between the hours', () {
    final t = tidesOf(readSea(sea()));
    expect(t.first.high, isTrue);
    expect(t.first.when, closeTo(now + 3.3 * 3600, 300));
    expect(t.first.level, closeTo(1.5, 0.05));
    expect(t[1].high, isFalse);
    expect(t[1].when - t[0].when, closeTo(6.21 * 3600, 400));
    expect(readSea({'hourly': 3}), isEmpty);
    expect(tidesOf(const []), isEmpty);
  });

  testWidgets('outdoor-7: the page of the sea', (t) async {
    final n = FakeNet({'marine-api.open-meteo.com': sea()});
    await pumpApp(t, route: '/sea', size: const Size(390, 1800), overrides: [n.override]);
    await until(t, find.textContaining('High water'));
    expect(find.textContaining('every 8 seconds'), findsOneWidget);
    // Only the area leaves the device.
    expect(n.asked.firstWhere((a) => a.uri.host.startsWith('marine')).uri.queryParameters['latitude'], '28.6');
  });

  testWidgets('outdoor-4: the skyline of the test region, turned with a finger', (t) async {
    await pumpApp(t, route: '/peaks', size: const Size(390, 1600), overrides: [FakeNet().override]);
    await until(t, find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains('No named peak')));
    await t.drag(find.bySemanticsLabel(RegExp('The skyline to the')), const Offset(-150, 0));
    await settle(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['/peaks', '/huts', '/sea']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      expect(MapLayers.all.value.map((l) => l.id), containsAll(['slopes', 'contours', 'trails', 'snow', 'sea']));
      await t.pumpWidget(const SizedBox());
    }
  });
}
