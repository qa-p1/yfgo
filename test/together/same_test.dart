import 'dart:io';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/db/db.dart' hide Row;
import 'package:yfgo/core/link/same.dart';
import 'package:yfgo/core/link/sent.dart';
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/system/backup.dart';
import 'package:yfgo/trips/trip.dart';

import '../app.dart';
import '../net.dart';
import '../relay.dart';

class _Fresh extends Settings {
  @override
  Map<String, Object?> build() => const {};
  @override
  Future<void> write() async {}
}

const tea = Spot(at: (77.21, 28.63), name: 'Sharma Tea', kind: 'tea'),
    fort = Spot(at: (77.24, 28.65), name: 'Red Fort', kind: 'fort');

void main() {
  late Relay relay;
  setUp(() {
    relay = Relay();
    SameNow.wait = const Duration(milliseconds: 20);
  });

  /// A second device, without a window.
  ProviderContainer other() {
    final box = ProviderContainer(
      overrides: [
        dbProvider.overrideWith((ref) {
          final db = Db.memory();
          ref.onDispose(db.close);
          return db;
        }),
        settingsProvider.overrideWith(_Fresh.new),
        FakeNet().override,
      ],
    );
    box.read(clientProvider).line = (_) async => relay.open();
    box
      ..listen(sameProvider, (_, _) {})
      ..listen(yourPlacesProvider, (_, _) {})
      ..listen(listsProvider, (_, _) {});
    return box;
  }

  Future<ProviderContainer> app(WidgetTester t, String route, {Object? extra}) async {
    final box = await pumpApp(
      t,
      route: route,
      extra: extra,
      size: const Size(390, 1800),
      overrides: [FakeNet().override, settingsProvider.overrideWith(_Fresh.new)],
    );
    box.read(clientProvider).line = (_) async => relay.open();
    box.listen(yourPlacesProvider, (_, _) {});
    return box;
  }

  Future<void> end(WidgetTester t, List<ProviderContainer> l) async {
    await t.pumpWidget(const SizedBox());
    for (final b in l) {
      b.dispose();
    }
    await t.pump(const Duration(seconds: 3));
  }

  List<String> names(ProviderContainer b) => [for (final y in b.read(yourPlacesProvider)) y.title]..sort();

  testWidgets('system-7: two devices with one code have the same, the newer word wins, and what is removed is gone', (
    t,
  ) async {
    final a = await app(t, '/devices'), b = other();
    await settle(t);
    await t.runAsync(() => a.read(yourPlaces).set(tea, {'saved': true, 'note': 'ginger'}));
    await t.runAsync(() => b.read(yourPlaces).set(fort, {'saved': true}));
    await t.tap(find.text('Connect another device'));
    await settle(t);
    final link = a.read(sameProvider).all.single.link;
    expect(Same.read('Open this: $link\n')!.secret, a.read(sameProvider).all.single.secret);
    b.read(sameProvider.notifier).join(link);
    await untilTrue(t, () => names(a).length == 2 && names(b).length == 2);
    expect(names(b), ['Red Fort', 'Sharma Tea']);
    await settle(t);
    expect(find.text('One other device takes part'), findsOneWidget);
    // No relay sees a word of it.
    expect(relay.kept.values.map((e) => '$e').join(), isNot(contains('Sharma')));

    await t.runAsync(() => b.read(yourPlaces).set(tea, {'note': 'cardamom'}));
    await untilTrue(t, () => a.read(yourPlacesProvider).any((y) => y.note == 'cardamom'));
    await t.runAsync(() => a.read(yourPlaces).set(fort, {'saved': null}));
    await untilTrue(t, () => names(b).length == 1);
    // It comes to rest: nobody goes on telling the same.
    await settle(t, rounds: 30);
    final came = relay.came;
    await settle(t, rounds: 30);
    expect(relay.came, came);
    await end(t, [a, b]);
  });

  testWidgets('saved-5: friends fill one list, and see nothing else', (t) async {
    final a = await app(t, '/saved'), b = other();
    await settle(t);
    final id = (await t.runAsync(() => a.read(placeLists).make('Weekend')))!;
    await t.runAsync(() => a.read(placeLists).put(tea, id, on: true));
    await t.runAsync(() => a.read(yourPlaces).set(tea, {'rating': 5}));
    await t.runAsync(() => a.read(yourPlaces).set(fort, {'saved': true, 'note': 'secret'}));
    final s = a.read(sameProvider.notifier).start(SameWhat.list, id: id, name: 'Weekend');
    b.read(sameProvider.notifier).join(s.link);
    await untilTrue(t, () => names(b).length == 1);
    final y = b.read(yourPlacesProvider).single;
    expect((y.title, y.rating, y.lists.join()), ('Sharma Tea', 0, id));
    expect(b.read(listsProvider).any((l) => l.id == id && l.name == 'Weekend'), isTrue);

    await t.runAsync(() => b.read(placeLists).put(fort, id, on: true));
    await untilTrue(t, () => a.read(yourPlacesProvider).any((y) => y.spot.name == 'Red Fort' && y.lists.contains(id)));
    expect(a.read(yourPlacesProvider).firstWhere((y) => y.spot.name == 'Red Fort').note, 'secret');
    // Taken out by one, it is out for all, and does not come back.
    await t.runAsync(() => b.read(placeLists).put(tea, id, on: false));
    await untilTrue(
      t,
      () => !a.read(yourPlacesProvider).any((y) => y.spot.name == 'Sharma Tea' && y.lists.contains(id)),
    );
    await settle(t, rounds: 30);
    expect(b.read(yourPlacesProvider).any((y) => y.spot.name == 'Sharma Tea' && y.lists.contains(id)), isFalse);
    expect(a.read(yourPlacesProvider).firstWhere((y) => y.spot.name == 'Sharma Tea').rating, 5);
    await end(t, [a, b]);
  });

  testWidgets('trips-10: one trip with its days, and no other', (t) async {
    final a = await app(t, '/trips'), b = other();
    await settle(t);
    await t.runAsync(() async {
      final db = a.read(dbProvider);
      await db.put(Table.trips, {'is': 'trip', 'name': 'Goa', 'where': fort.toJson()}, id: 'goa');
      await db.put(Table.days, {'is': 'stop', 'trip': 'goa', 'spot': tea.toJson()}, id: 'x1');
      await db.put(Table.days, {'is': 'stop', 'trip': 'other', 'spot': tea.toJson()}, id: 'x2');
    });
    final s = a.read(sameProvider.notifier).start(SameWhat.trip, id: 'goa');
    b.read(sameProvider.notifier).join(s.link);
    var l = <Object?>[];
    for (var i = 0; i < 100 && l.isEmpty; i++) {
      await settle(t);
      l = (await t.runAsync(() => b.read(dbProvider).all(Table.days)))!;
    }
    expect(l.length, 1);
    expect(b.listen(stopProvider('x1'), (_, _) {}), isNotNull);
    await end(t, [a, b]);
  });

  testWidgets('a scanned code asks before it connects anything', (t) async {
    final s = Same(secret: 'A' * 43, what: SameWhat.all);
    final a = await app(t, '/same', extra: s.link);
    await settle(t);
    expect(a.read(sameProvider).all, isEmpty);
    await t.tap(find.text('Connect this device'));
    await settle(t);
    expect(a.read(sameProvider).all.single.secret, s.secret);
    expect(Same.read('yfgo://same/all/#short'), isNull);
    await end(t, [a]);
  });

  testWidgets('system-8: one file, sealed with a word, brings everything back', (t) async {
    final a = await app(t, '/backup');
    await settle(t);
    await t.runAsync(() async {
      await a.read(yourPlaces).set(tea, {'saved': true, 'note': 'ginger'});
      a.read(settingsProvider.notifier).put(const Setting('keys.tomtom', ''), 'k123');
    });
    await settle(t);
    await t.runAsync(() async {
      final open = await (await a.read(backupProvider).make()).readAsBytes();
      expect(Backup.sealed(open), isFalse);
      final sealed = await (await a.read(backupProvider).make(word: 'mango')).readAsBytes();
      expect(Backup.sealed(sealed), isTrue);
      final b = other();
      await expectLater(b.read(backupProvider).bring(sealed, word: 'apple'), throwsA(anything));
      await expectLater(b.read(backupProvider).bring(sealed), throwsA(anything));
      expect(await b.read(backupProvider).bring(open), 1);
      expect(b.read(settingsProvider)['keys.tomtom'], isNull);
      expect(await b.read(backupProvider).bring(sealed, word: 'mango'), 0);
      expect(b.read(settingsProvider)['keys.tomtom'], 'k123');
      expect((await b.read(dbProvider).all(Table.places)).single['note'], 'ginger');
      await expectLater(b.read(backupProvider).bring(await File('pubspec.yaml').readAsBytes()), throwsA(anything));
      b.dispose();
    });
    // The bin: a removed place comes back with a tap.
    await t.runAsync(() => a.read(yourPlaces).set(tea, {'saved': null, 'note': null}));
    await settle(t);
    await t.tap(find.text('Sharma Tea').first);
    await settle(t);
    expect(names(a), ['Sharma Tea']);
    await end(t, [a]);
  });

  testWidgets('the pages on the smallest phone with large words', (t) async {
    for (final r in ['/devices', '/backup']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('pc-7: a trip from one device waits on the start page of the other', (t) async {
    final a = await app(t, '/'), b = other();
    await settle(t);
    final same = a.read(sameProvider.notifier).start(SameWhat.all);
    b.read(sameProvider.notifier).join(same.link);
    b.listen(sentHere, (_, _) {});
    // From the phone to the computer.
    await t.runAsync(() => a.read(sending).send(fort, stops: [tea], by: 'walk'));
    await untilTrue(t, () => b.read(sentHere).isNotEmpty);
    final s = b.read(sentHere).single;
    expect((s.to.title, s.stops.single.title, s.by, s.isTrip), ('Red Fort', 'Sharma Tea', 'walk', true));
    expect(a.read(sentHere), isEmpty, reason: 'it does not wait where it came from');
    // And back: it shows as a card, and closing it takes it from both.
    await t.runAsync(() => b.read(sending).send(tea));
    await untilTrue(t, () => a.read(sentHere).isNotEmpty);
    await settle(t);
    expect(find.text('Sharma Tea'), findsWidgets);
    await t.runAsync(() => a.read(sending).done(a.read(sentHere).single));
    await settle(t);
    expect(a.read(sentHere), isEmpty);
    await end(t, [b]);
  });
}
