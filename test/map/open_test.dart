import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' hide Finder;
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/me.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/search/finder.dart';

import '../app.dart';
import '../net.dart';

void main() {
  const agra = (78.0421, 27.1751);

  testWidgets('the map opens where the person is, and stays where somebody put it', (t) async {
    for (final touched in [false, true]) {
      final box = await pumpApp(t, at: null, overrides: [FakeNet().override]);
      final hands = box.read(mapProvider);
      hands
        ..cam.value = const Cam(agra, 16)
        ..moved = touched;
      // Tests have no engine for the map, and so not what draws the person on it.
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: box,
          child: MediaQuery(
            data: const MediaQueryData(),
            child: MeOnMap(hands: hands),
          ),
        ),
      );
      box.read(meProvider.notifier).hear(Here(delhi, when: Clock.unix.toDouble(), off: 8));
      await settle(t);
      expect(metresBetween(hands.cam.value!.at, touched ? agra : delhi), lessThan(50));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }
  });

  testWidgets('a name that is not where the map lies is looked for around the person', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    await t.runAsync(() async {
      final f = Finder(box)..view = (78.03, 27.16, 78.05, 27.18);
      // From Agra neither the cafe nor the street is known.
      await f.type('starbucks connaught place');
      expect(f.places.map((p) => p.name.toLowerCase()).join(' '), contains('starbucks'));
      f.dispose();
    });
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}
