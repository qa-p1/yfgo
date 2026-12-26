import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yfgo/core/entries.dart';
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/ui/chip.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/map/ui/place_row.dart';
import 'package:yfgo/router.dart';

import 'app.dart';
import 'net.dart';

/// Every way into a page, as a finger takes it. The first file that went to a phone had a button without a page behind it.
void main() {
  testWidgets('each button of the bottom bar opens its place, and leads back', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    final router = box.read(routerProvider);
    const names = ['Map', 'Around', 'Saved', 'Trips', 'You'];
    for (final i in [1, 2, 3, 4, 0, 3, 1, 4, 2, 0]) {
      await t.tap(find.bySemanticsLabel(names[i]).last);
      await settle(t);
      expect(t.takeException(), isNull, reason: names[i]);
      expect(router.state.uri.path, roots[i]);
      expect(find.bySemanticsLabel(names[i]), findsWidgets, reason: 'the bar stays at ${names[i]}');
    }
    expect(find.byType(MapChip), findsWidgets);
  });

  testWidgets('an address that nobody has leads to the map', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    final router = box.read(routerProvider);
    for (final to in ['/nothing', '/trips/nothing', '/place/12/x', '/saved/gone?x=1']) {
      router.go(to);
      await settle(t);
      expect(t.takeException(), isNull, reason: to);
      expect(router.state.uri.path, '/', reason: to);
      router.push(to);
      await settle(t);
      expect(t.takeException(), isNull, reason: to);
      expect(find.bySemanticsLabel('You'), findsWidgets, reason: to);
    }
  });

  testWidgets('every page that a list names is there', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    for (final p in box.read(partsProvider)) {
      for (final e in p.entries) {
        expect(hasPageOf(box.read(partsProvider), e.route), isTrue, reason: e.route);
      }
    }
    for (final r in roots.skip(1)) {
      expect(hasPageOf(box.read(partsProvider), r), isTrue, reason: r);
    }
  });

  testWidgets('no two folders have a page at the same address', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    final all = [
      for (final p in box.read(partsProvider))
        for (final r in p.routes.whereType<GoRoute>()) r.path,
    ];
    expect({
      for (final r in all)
        if (all.where((x) => x == r).length > 1) r,
    }, isEmpty);
  });

  testWidgets('every page of the lists opens without a fault', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    final router = box.read(routerProvider);
    final routes = {
      for (final p in box.read(partsProvider))
        for (final e in p.entries) e.route,
    };
    for (final r in routes) {
      router.push(r);
      await settle(t, rounds: 5);
      expect(t.takeException(), isNull, reason: r);
      router.go('/');
      await settle(t, rounds: 2);
      expect(t.takeException(), isNull, reason: 'back from $r');
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('the start page, pulled up, has what is near and what was opened last', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    await t.runAsync(
      () => box
          .read(recents)
          .add(
            spot: const Spot(at: (77.2165, 28.6271), name: 'Jantar Mantar', kind: 'sight', source: 'you'),
          ),
    );
    await t.tap(find.bySemanticsLabel('Make larger'));
    await until(t, find.text('Last'));
    expect(find.text('Jantar Mantar'), findsWidgets);
    await until(t, find.byType(PlaceRow).at(3));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('somebody who taps twice keeps one thing and closes one page', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    final router = box.read(routerProvider);
    router.go('/saved');
    await settle(t);
    // Alone, without a page under it: before, the app had no page left at all.
    router.go('/saved/list');
    await settle(t);
    await t.enterText(find.byType(EditableText).first, 'Food');
    await settle(t, rounds: 3);
    final keep = find.text('Make the list');
    await t.ensureVisible(keep);
    await t.tap(keep);
    await t.pump(const Duration(milliseconds: 20));
    await t.tap(keep, warnIfMissed: false);
    // It is written to the disk first, which takes longer on a machine that is busy.
    final clock = Stopwatch()..start();
    while (router.state.uri.path == '/saved/list' && clock.elapsed < const Duration(seconds: 8)) {
      await settle(t, rounds: 2);
    }
    await settle(t);
    expect(t.takeException(), isNull);
    expect(router.state.uri.path, isNot('/saved/list'));
    expect(box.read(listsProvider).where((l) => l.name == 'Food'), hasLength(1));
  });
}
