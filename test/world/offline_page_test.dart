import 'dart:io';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/net/line.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/download.dart';
import 'package:yfgo/world/draw_page.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/keep.dart';
import 'package:yfgo/world/offline_page.dart';
import 'package:yfgo/world/regions.dart';
import 'package:yfgo/world/save_page.dart';
import 'package:yfgo/world/trip_page.dart';
import 'package:yfgo/world/update.dart';

import '../app.dart';
import '../net.dart';
import 'little_world.dart';

void main() {
  setUp(FarFile.forget);

  testWidgets('offline-1, 2, 3: draw an area, see its size, choose, and it is there', (tester) async {
    final net = FakeNet(littleWorld());
    final box = await pumpApp(tester, region: false, route: '/offline', overrides: [net.override]);
    await until(tester, find.text('Any place, any size.'));
    expect(find.text('Nothing is saved yet.'), findsOneWidget);
    await tester.tap(find.text('Draw an area'));
    await until(tester, find.byType(DrawAreaPage));
    // Around the middle of the map, with a finger.
    final g = await tester.startGesture(const Offset(140, 200));
    final sizes = <String>{};
    for (final p in const [Offset(240, 190), Offset(300, 300), Offset(200, 380), Offset(130, 330), Offset(138, 210)]) {
      await g.moveTo(p);
      await settle(tester, rounds: 6);
      sizes.addAll(find.textContaining(RegExp(r'^[\d,.]+ [KM]B$')).evaluate().map((e) => (e.widget as Text).data!));
    }
    await g.up();
    await settle(tester);
    expect(sizes.length, greaterThan(1), reason: 'the size counts while the finger moves: $sizes');
    await tester.tap(find.text('Choose what goes in'));
    await until(tester, find.byType(SavePage));
    await until(tester, find.text('Search'));
    await settle(tester);
    expect(find.text('Heights'), findsNothing, reason: 'nobody answers for heights, so they are not offered');
    await tester.enterText(find.byType(EditableText).first, 'Home');
    await tester.tap(find.text('Save').last);
    await until(tester, find.byType(OfflinePage));
    bool whole() => box.read(downloadsProvider).isEmpty && box.read(regionsProvider).isNotEmpty;
    for (var i = 0; i < 12 && !whole(); i++) {
      await settle(tester, rounds: 20);
    }
    final r = box.read(regionsProvider).single;
    expect((r.name, r.auto), ('Home', false));
    expect(r.parts.keys.toSet(), {Part.map, Part.places, Part.routes, Part.limits});
    await until(tester, find.text('Home'));
    expect(find.textContaining('data of'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a country, a state and a city are found by name', (tester) async {
    final net = FakeNet(littleWorld());
    await pumpApp(tester, route: '/offline', overrides: [net.override]);
    await until(tester, find.text('Choose a place'));
    await until(tester, find.text('India'));
    expect(find.text('Delhi'), findsWidgets, reason: 'where you are comes first');
    await tester.enterText(find.byType(EditableText).first, 'himach');
    await until(tester, find.text('Himachal Pradesh'));
    await tester.enterText(find.byType(EditableText).first, 'nepal');
    await until(tester, find.text('Nepal'));
    await tester.enterText(find.byType(EditableText).first, 'xyzzy');
    await until(tester, find.textContaining('No country, state or city'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a region: rename, what it holds, remove', (tester) async {
    final box = await pumpApp(tester, route: '/offline/region/delhi', overrides: [FakeNet(littleWorld()).override]);
    await until(tester, find.textContaining('Data of'));
    expect(find.text('Ways'), findsOneWidget);
    final list = find.byType(Scrollable).last;
    for (var i = 0; i < 3; i++) {
      await tester.drag(list, const Offset(0, -500));
      await settle(tester, rounds: 3);
    }
    await settle(tester);
    await tester.tap(find.text('Remove from this device'));
    await until(tester, find.text('Remove it'));
    await settle(tester, rounds: 6); // the sheet comes up
    await tester.tap(find.text('Remove it'));
    for (var i = 0; i < 6 && box.read(regionsProvider).isNotEmpty; i++) {
      await settle(tester);
    }
    expect(box.read(regionsProvider), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline-10: only offline says what it lacks and asks nobody', (tester) async {
    final net = FakeNet(littleWorld())..offline = true;
    final box = await pumpApp(tester, route: '/offline', overrides: [net.override]);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    box.read(routerProvider).push('/offline/save');
    await until(tester, find.text('Try again'));
    expect(find.textContaining('Only offline'), findsWidgets);
    expect(net.asked, isEmpty);
  });

  testWidgets('offline-4: a band along a way, wider at its stops', (tester) async {
    final net = FakeNet(littleWorld());
    await pumpApp(
      tester,
      overrides: [net.override],
      route: '/offline/trip',
      extra: const TripAsk(
        line: [(77.21, 28.628), (77.224, 28.637)],
        stops: [(77.21, 28.628), (77.224, 28.637)],
        name: 'To work',
      ),
    );
    await until(tester, find.textContaining(RegExp(r'^[\d,.]+ [KM]B$')));
    await tester.tap(find.text('Choose what goes in'));
    await until(tester, find.byType(SavePage));
    await until(tester, find.text('To work'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('all pages fit a small phone with large words, and a wide window', (tester) async {
    for (final (size, words) in const [(Size(320, 568), 1.6), (Size(1280, 820), 1.0), (Size(844, 390), 1.0)]) {
      final box = await pumpApp(tester, size: size, words: words, overrides: [FakeNet(littleWorld()).override]);
      for (final r in const [
        '/offline',
        '/offline/draw',
        '/offline/save',
        '/offline/trip',
        '/offline/region/delhi',
        '/offline/folders',
        '/offline/before',
        '/offline/take',
      ]) {
        box.read(routerProvider).go(r);
        await settle(tester, rounds: 14);
        final list = find.byType(Scrollable).hitTestable();
        if (list.evaluate().isNotEmpty) {
          await tester.drag(list.first, const Offset(0, -900), warnIfMissed: false);
          await settle(tester, rounds: 3);
        }
        expect(tester.takeException(), isNull, reason: '$r at $size');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('offline-6: before a trip it asks once, then keeps home and where you go', (tester) async {
    Tell.kept = [];
    addTearDown(() => Tell.kept = null);
    final net = FakeNet(littleWorld());
    final box = await pumpApp(tester, region: false, overrides: [net.override]);
    final now = Clock.unix;
    box.read(dbProvider).put(Table.trips, {
      'name': 'Goa',
      'start': now + 5 * 86400,
      'end': now + 9 * 86400,
      'stops': [
        [delhi.$1, delhi.$2],
      ],
    }, id: 'goa').ignore();
    await untilTrue(tester, () => Tell.kept!.isNotEmpty);
    expect(Tell.kept!.single.$3, contains('Goa'));
    expect(box.read(downloadsProvider), isEmpty, reason: 'nothing before a yes');
    // More has to stay free than any disk has: then it waits, whatever this machine has left.
    final s = box.read(settingsProvider.notifier)..put(keepFree, 1 << 30);
    box.read(routerProvider).push('/offline/before');
    await until(tester, find.text('Goa'));
    await tester.tap(find.text('Where you are going'));
    await settle(tester, rounds: 40);
    expect(box.read(downloadsProvider), isEmpty, reason: 'no room');
    expect(box.read(regionsProvider), isEmpty, reason: 'no room');
    s.put(keepFree, 0);
    box.read(keepProvider).look().ignore();
    for (var i = 0; i < 12 && box.read(regionsProvider).isEmpty; i++) {
      await settle(tester, rounds: 20);
    }
    expect(box.read(regionsProvider).single.name, 'Goa');
    expect(Tell.kept!.length, 1);
    for (var i = 0; i < 12 && box.read(downloadsProvider).isNotEmpty; i++) {
      await settle(tester, rounds: 20);
    }
  });

  test('offline-5: updates come at night on Wi-Fi, and an old map at any hour', () {
    final night = DateTime(2027, 1, 20, 2), day = DateTime(2027, 1, 20, 14);
    final made = DateTime.utc(2026, 12, 24).millisecondsSinceEpoch ~/ 1000;
    expect(mayUpdate(line: Line.free, now: night, made: made), isTrue);
    expect(mayUpdate(line: Line.free, now: day, made: made), isFalse);
    expect(mayUpdate(line: Line.counted, now: night, made: made), isFalse);
    expect(mayUpdate(line: Line.free, now: DateTime(2027, 4, 1, 14), made: made), isTrue);
    final world = readWorldList(littleWorld()['github.com/qa-p1/yfgo/releases/download/world/world.json']! as String);
    Region r(String version, int when) => Region(
      folder: Directory('/x'),
      id: 'a',
      name: '',
      shape: '{}',
      parts: const {Part.map: 1},
      made: when,
      versions: {Part.map: version},
    );
    expect(isNewer(world, r('20261124', made - 30 * 86400)), isTrue);
    expect(isNewer(world, r('20261224', made)), isFalse);
    expect(Clock.unix, greaterThan(0));
  });
}
