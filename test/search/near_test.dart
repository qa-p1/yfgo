import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/map/finger.dart';
import 'package:yfgo/map/ui/place_row.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/search/along.dart';
import 'package:yfgo/search/around_page.dart';
import 'package:yfgo/search/home_near.dart';
import 'package:yfgo/search/nearest_page.dart';
import 'package:yfgo/search/picture.dart';
import 'package:yfgo/search/search.dart';
import 'package:yfgo/world/regions.dart';

import '../app.dart';
import '../net.dart';

void main() {
  tearDown(() => Clock.now = DateTime.now);

  testWidgets('a chip under the field shows all of a kind, on the map too', (t) async {
    final box = await pumpApp(t);
    await t.tap(find.text('Coffee'));
    await settle(t);
    expect(find.textContaining('Cafe', findRichText: true), findsWidgets);
    expect((((box.read(mapProvider).drawn['pins']! as Map)['features']) as List).length, 12);
    await t.tap(find.text('Filters'));
    await settle(t);
    await t.tap(find.text('Vegan'));
    await settle(t);
    await t.tap(find.text('Done'));
    await settle(t);
    expect(find.text('Filters, 1'), findsOneWidget);
    // Back takes the marks away.
    box.read(routerProvider).pop();
    await settle(t);
    expect(box.read(mapProvider).drawn.containsKey('pins'), isFalse);
  });

  testWidgets('beside the map stands what is good where the map is now, not where it was', (t) async {
    final box = await pumpApp(t, size: const Size(1280, 1600));
    final map = box.read(mapProvider);
    List<double> far() => [
      for (final r in t.widgetList<PlaceRow>(
        find.descendant(of: find.byType(HomeNear), matching: find.byType(PlaceRow)),
      ))
        metresBetween(r.spot.at, map.middle),
    ];
    await untilTrue(t, () => far().isNotEmpty);
    final there = (map.middle.$1 + 0.012, map.middle.$2 + 0.004);
    await map.fly(there, zoom: 16);
    expect(metresBetween(map.middle, there), lessThan(50));
    expect(far().reduce((a, b) => a < b ? a : b), greaterThan(300), reason: 'the places of before');
    await untilTrue(t, () => far().isNotEmpty && far().first < 700);
  });

  testWidgets('find-7: the nearest help by real walking time, without internet', (t) async {
    final net = FakeNet()..offline = true;
    final box = await pumpApp(t, overrides: [net.override], route: '/nearest', size: const Size(390, 1800));
    await until(t, find.text('Pharmacy'));
    for (final s in ['Hospital', 'Police', 'Toilet', 'Water', 'Cash', 'Fuel', 'Station']) {
      expect(find.text(s), findsOneWidget);
    }
    expect(net.asked, isEmpty);
    await t.runAsync(() async {
      final l = await nearestHelp(await box.read(engineProvider.future), delhi, Latest());
      expect(l.length, 8);
      for (final h in l.where((h) => h.place != null && !h.guessed)) {
        // Nobody walks faster than the straight line at 7 km/h.
        expect(h.seconds, greaterThan(h.metres / 2));
      }
    });
  });

  testWidgets('find-9: only what is inside the line is found', (t) async {
    final box = await pumpApp(t, route: '/search/draw', size: const Size(390, 844));
    final g = await t.startGesture(const Offset(80, 120));
    for (final p in const [Offset(300, 120), Offset(300, 380), Offset(80, 380), Offset(82, 125)]) {
      await g.moveTo(p);
      await t.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await until(t, find.textContaining('inside your line'));
    // The page before may have left an empty list there.
    await untilTrue(
      t,
      () => ((box.read(mapProvider).drawn['pins'] as Map?)?['features'] as List?)?.isNotEmpty ?? false,
    );
    final ring =
        ((((box.read(mapProvider).drawn['area']! as Map)['features'] as List).first as Map)['geometry'] as Map);
    final edge = ((ring['coordinates'] as List).first as List).cast<List<Object?>>();
    final west = edge.map((p) => p[0]! as double).reduce((a, b) => a < b ? a : b);
    final east = edge.map((p) => p[0]! as double).reduce((a, b) => a > b ? a : b);
    final pins = ((box.read(mapProvider).drawn['pins']! as Map)['features'] as List).cast<Map>();
    expect(pins, isNotEmpty);
    for (final p in pins) {
      final x = ((p['geometry'] as Map)['coordinates'] as List).first as double;
      expect(x, inInclusiveRange(west, east));
    }
    expect(find.byType(FingerLine), findsNothing);
  });

  testWidgets('find-6: the minutes that a stop adds are those of two real ways', (t) async {
    final box = await pumpApp(t);
    await t.runAsync(() async {
      final e = await box.read(engineProvider.future);
      const to = (77.2295, 28.6129);
      final l = await Latest()(
        (stop) => alongTrip(
          e,
          from: delhi,
          to: to,
          only: const YfFilter(flags: [], open: false, kinds: ['cafe']),
          stop: stop,
        ),
      );
      expect(l, isNotEmpty);
      for (var i = 1; i < l.length; i++) {
        expect(l[i].adds, greaterThanOrEqualTo(l[i - 1].adds));
      }
      Future<double> way(List<(double, double)> stops) async {
        final w = await Latest()(
          (stop) => e.roads!.ways(
            trip: YfTrip.simple(stops: stops, by: YfBy.car, wish: YfWish.fast, when: Clock.unix),
            stop: stop,
          ),
        );
        return w.first.about().seconds;
      }

      final straight = await way([delhi, to]);
      for (final h in l.take(3)) {
        final p = (h.place.lon, h.place.lat);
        final real = await way([delhi, p]) + await way([p, to]) - straight;
        expect((real - h.adds).abs(), lessThan(100), reason: '${h.place.name} $real ${h.adds}');
      }
    });
  });

  testWidgets('the page along a way gives a stop back', (t) async {
    final box = await pumpApp(t, size: const Size(390, 3600));
    Spot? got;
    final line = [for (var i = 0; i <= 20; i++) (77.2167 + i * 0.0006, 28.6315 - i * 0.0009)];
    box
        .read(routerProvider)
        .push<Spot>(
          '/along',
          extra: AlongAsk(line: line, to: line.last, kind: 'cafe', pick: true),
        )
        .then((s) => got = s);
    await until(t, find.textContaining('Minutes that each stop adds'));
    await t.tap(find.textContaining('Cafe,', findRichText: true).first);
    await settle(t);
    expect(got, isNotNull);
  });

  testWidgets('find-5: around me, by the hour, and never a closed place', (t) async {
    final box = await pumpApp(t);
    await t.runAsync(() async {
      final index = (await box.read(engineProvider.future)).index!;
      // 16:30 and 23:30 in Delhi, and 9:00.
      for (final (now, title) in [
        (1765278000, 'Worth it before dark'),
        (1765303200, 'Perhaps open now, call first'),
        (1765251000, 'For the morning'),
      ]) {
        final l = await aroundParts(index, delhi, now, amounts: const Amounts());
        expect(l.map((p) => p.title), contains(title), reason: '$now');
        final ids = [
          for (final p in l)
            for (final n in p.places) n.place.id,
        ];
        expect(ids.toSet().length, ids.length, reason: 'no place twice');
      }
      final rain = await aroundParts(index, delhi, 1765264000, rain: true, amounts: const Amounts());
      expect(rain.first.title, 'Dry places');
    });
    box.read(routerProvider).go('/around');
    await until(t, find.text('Nearest help'));
    expect(t.takeException(), isNull);
  });

  testWidgets('find-10: the place in the words of a picture', (t) async {
    final box = await pumpApp(t);
    await t.runAsync(() async {
      final index = (await box.read(engineProvider.future)).index!;
      YfAsk ask(String words) => YfAsk(
        words: words,
        me: delhi,
        view: const YfBounds(west: 77.2, south: 28.6, east: 77.24, north: 28.65),
        when: Clock.unix,
        language: 'en',
        yours: const [],
        only: const YfFilter(flags: [], open: false, kinds: []),
        without: const [],
        pages: const [],
        limit: 400,
        most: 5,
      );
      final a = await findInText('Asha: Meet at Jantar Mantar, Sansad Marg, 5 pm\nOK!', index, delhi, ask);
      expect(a.places.first.name, contains('Jantar Mantar'));
      expect(a.hour, '5 pm');
      final b = await findInText('come to 28.6129, 77.2295', index, delhi, ask);
      expect(b.places.single.at.$2, closeTo(28.6129, 1e-6));
      final c = await findInText('milk, eggs and bread', index, delhi, ask);
      expect(c.hour, isNull);
    });
  });

  testWidgets('home is asked for once and then known', (t) async {
    final box = await pumpApp(t);
    box.read(yourPlaces).role(const Spot(at: (77.2275, 28.6005), name: 'Flat 4'), 'home').ignore();
    await untilTrue(t, () => box.read(roleProvider('home'))?.spot.name == 'Flat 4');
    box.read(yourPlaces).role(const Spot(at: (77.21, 28.61), name: 'New flat'), 'home').ignore();
    await untilTrue(t, () => box.read(roleProvider('home'))?.spot.name == 'New flat');
    expect(box.read(yourPlacesProvider).where((y) => y.role == 'home').single.spot.name, 'New flat');
  });

  for (final r in [
    '/around',
    '/nearest',
    '/near/restaurant',
    '/search/draw',
    '/search/link',
    '/search/picture',
    '/pick/map?title=x',
  ]) {
    testWidgets('$r fits on a small phone with large words, sideways and wide', (t) async {
      for (final s in const [Size(320, 568), Size(800, 360), Size(1280, 820)]) {
        await pumpApp(t, size: s, words: 1.6, overrides: [FakeNet().override], route: r);
        expect(t.takeException(), isNull, reason: '$r $s');
        await t.pumpWidget(const SizedBox());
      }
    });
  }
}
