import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart' hide Row;
import 'package:yfgo/core/rates.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/trips/legs.dart';
import 'package:yfgo/trips/money.dart';
import 'package:yfgo/trips/packing.dart';
import 'package:yfgo/trips/trip.dart';
import 'package:yfgo/trips/weather.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';
import '../net.dart';

const _city = Spot(at: delhi, name: 'New Delhi', kind: 'city', source: 'you');
const _janta = Spot(at: (77.2165, 28.6271), name: 'Jantar Mantar', kind: 'sight', source: 'you');
const _baoli = Spot(at: (77.2250, 28.6260), name: 'Agrasen ki Baoli', kind: 'ruins', source: 'you');
const _tea = Spot(at: (77.2195, 28.6330), name: 'Tea house', kind: 'cafe', source: 'you');

void main() {
  // Friday 25 December 2026, 08:00 in Delhi.
  setUp(() => Clock.now = () => DateTime.fromMillisecondsSinceEpoch(1798165800 * 1000));
  tearDown(() => Clock.now = DateTime.now);
  const first = 20812;

  testWidgets('trips-1, 2: a trip is made, a day is filled with real ways, reordered and undone', (t) async {
    final box = await pumpApp(t, size: const Size(390, 2400), overrides: [FakeNet().override], route: '/trips');
    expect(find.text('Where to next?'), findsOneWidget);
    late String id;
    await t.runAsync(() async => id = await box.read(trips).make(name: '', where: _city, first: first, days: 2));
    await until(t, find.text('New Delhi'));
    expect(find.text('Fri 25 Dec'), findsOneWidget);
    expect(find.text('Sat 26 Dec'), findsOneWidget);
    expect(find.text('Nothing planned for this day.'), findsOneWidget);
    await t.tap(find.text('Fill my day'));
    await until(t, find.text('Propose it'));
    await t.tap(find.text('Propose it'));
    await untilTrue(t, () => box.read(tripStops(id)).length >= 3);
    await until(t, find.text('Best order'));
    await settle(t);
    final l = box.read(tripStops(id));
    expect(l.length, greaterThanOrEqualTo(4));
    // The ways come from the saved streets.
    await untilTrue(t, () => box.read(dayProvider((id, 0)))?.busy == false);
    final v = box.read(dayProvider((id, 0)))!;
    expect(v.stands.skip(1).every((s) => s.leg!.sure), isTrue);
    expect(v.stands.every((s) => s.open != false), isTrue);
    expect(find.text(l.first.spot.title), findsWidgets);
    // What keep.dart needs for saving the maps before the trip.
    late Row row;
    await t.runAsync(() async => row = Row((await box.read(dbProvider).one(Table.trips, id))!));
    expect((row.r['stops']! as List).length, greaterThanOrEqualTo(1));
    expect(row.r['end']! as int, 1798137000 + 2 * 86400);
    // One place out, and back.
    box.read(routerProvider).push('/trips/stop', extra: l[1].id);
    await until(t, find.bySemanticsLabel(RegExp('^Take .* out')));
    await t.tap(find.bySemanticsLabel(RegExp('^Take .* out')));
    await untilTrue(t, () => box.read(tripStops(id)).length == l.length - 1);
    await until(t, find.text('Undo').hitTestable()); // it slides in
    await t.tap(find.text('Undo'));
    await untilTrue(t, () => box.read(tripStops(id)).length == l.length);
    expect([for (final s in box.read(tripStops(id))) s.id], [for (final s in l) s.id]);
    // Rides that were still asked for may end.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('the best order is found, a stay is longer, and a place moves to the other day', (t) async {
    final box = await pumpApp(t, size: const Size(390, 2400), overrides: [FakeNet().override], route: '/trips');
    late String id;
    await t.runAsync(() async {
      final all = box.read(trips);
      id = await all.make(name: 'Weekend', where: _city, first: first, days: 2);
      await all.add(id, 0, _tea);
      await all.add(id, 0, _janta);
      await all.add(id, 0, _baoli);
      await all.add(id, 0, const Spot(at: (77.2163, 28.6275), name: 'Beside it', kind: 'sight', source: 'you'));
    });
    await until(t, find.text('Best order'));
    await t.tap(find.text('Best order'));
    await untilTrue(t, () => box.read(tripStops(id)).map((s) => s.spot.name).toList().indexOf('Agrasen ki Baoli') != 2);
    box.read(routerProvider).push('/trips/stop', extra: box.read(tripStops(id)).first.id);
    await until(t, find.bySemanticsLabel('Longer'));
    final stay = box.read(tripStops(id)).first.stay;
    await t.tap(find.bySemanticsLabel('Longer'));
    await untilTrue(t, () => box.read(tripStops(id)).first.stay > stay);
    await t.tap(find.text('Car'));
    await untilTrue(t, () => box.read(tripStops(id)).first.by == Travel.car.name);
    await t.tap(find.text('Move it to another day'));
    await until(t, find.text('To which day?'));
    await settle(t);
    await t.tap(find.text('Sat 26 Dec').last);
    await untilTrue(t, () => box.read(tripStops(id)).last.day == 1);
  });

  test('trips-5: everybody is even after the fewest payments', () {
    const rates = Rates({'EUR': 1, 'INR': 100, 'USD': 1.25});
    final s = settleUp(
      const [
        Pay(id: '1', amount: 3000, code: 'INR'),
        Pay(id: '2', amount: 10, code: 'EUR', who: 'Asha', others: ['me', 'Kabir']),
        Pay(id: '3', amount: 12.5, code: 'USD', who: 'Kabir'),
        Pay(id: '4', amount: 5, code: 'XYZ'),
      ],
      const [me, 'Asha', 'Kabir'],
      'INR',
      rates,
    );
    expect(s.sum, 5000);
    expect(s.balance[me], closeTo(3000 - 1000 - 500 - 1000 / 3, 0.01));
    expect(s.balance.values.fold(0.0, (a, b) => a + b), closeTo(0, 0.01));
    expect(s.owes.length, lessThanOrEqualTo(2));
    expect(s.left, {'XYZ': 5});
    final after = {...s.balance};
    for (final o in s.owes) {
      after[o.from] = after[o.from]! + o.amount;
      after[o.to] = after[o.to]! - o.amount;
    }
    expect(after.values.every((x) => x.abs() < 0.02), isTrue);
    expect(settleUp(const [], const [me], 'EUR', Rates.none).owes, isEmpty);
  });

  test('trips-6: the list follows the weather, the plan and the plugs', () {
    List<String> keys(List<(String, List<Pack>)> l) => [for (final g in l) ...g.$2.map((p) => p.key)];
    const cold = TripWeather([DayWeather(1, 9, 21, 0), DayWeather(2, 10, 22, 4)]);
    final a = packFor(
      days: 2,
      weather: cold,
      kinds: {'temple'},
      plugs: ['C', 'D', 'M'],
      homePlugs: ['A', 'B'],
      abroad: true,
      flies: true,
    );
    expect(keys(a), containsAll(['jacket', 'umbrella', 'cover', 'adapter', 'papers']));
    expect(keys(a), isNot(contains('shorts')));
    final b = packFor(
      days: 9,
      weather: const TripWeather([DayWeather(1, 24, 33, 0)]),
      kinds: {'beach'},
      plugs: ['C'],
      homePlugs: ['C'],
      abroad: true,
    );
    expect(keys(b), containsAll(['shorts', 'swim', 'sun']));
    expect(keys(b), isNot(contains('adapter')));
    expect(keys(b), isNot(contains('umbrella')));
    // Nothing is claimed about weather that nobody knows.
    expect(keys(packFor(days: 2)), isNot(contains('jacket')));
  });

  testWidgets('trips-9: good to know in India, with no internet', (t) async {
    await pumpApp(
      t,
      size: const Size(390, 3600),
      overrides: [(FakeNet()..offline = true).override],
      route: '/trips/country',
    );
    await until(t, find.textContaining('India'));
    expect(find.text('Police'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('Plugs C, D, M'), findsOneWidget);
    expect(find.text('People drive on the left'), findsOneWidget);
    expect(find.textContaining('Tap water'), findsWidgets);
    expect(find.text('Public holiday'), findsWidgets);
  });

  testWidgets('money: who owes whom, from the page', (t) async {
    final box = await pumpApp(t, size: const Size(390, 1800), overrides: [FakeNet().override], route: '/trips');
    late String id;
    await t.runAsync(() async {
      id = await box.read(trips).make(name: 'Weekend', where: _city, first: first, days: 1);
      await box.read(trips).set(id, {
        'people': ['Asha'],
      });
    });
    await until(t, find.text('Money'));
    await t.tap(find.text('Money'));
    await until(t, find.text('Somebody paid'));
    await t.tap(find.text('Somebody paid'));
    await settle(t);
    await t.enterText(find.byType(EditableText).first, '1280');
    await t.pump();
    await t.tap(find.text('Keep it'));
    await until(t, find.textContaining('Asha owes you'));
    expect(find.textContaining('640'), findsWidgets);
    await t.tap(find.textContaining('Asha owes you'));
    await until(t, find.text('Everybody is even.'));
  });

  testWidgets('every page of Trips holds with the largest words on the smallest phone, and on a computer', (t) async {
    for (final size in const [Size(320, 568), Size(1440, 900)]) {
      final box = await pumpApp(t, overrides: [FakeNet().override], size: size, words: 1.6, route: '/trips');
      late String id, stop, book;
      await t.runAsync(() async {
        final all = box.read(trips);
        id = await all.make(name: 'Two long days in the old and the new city', where: _city, first: first, days: 3);
        stop = await all.add(id, 0, _janta, note: 'Ask for the guide with the red hat');
        await all.add(id, 0, _baoli, time: 60);
        await all.set(id, {
          'people': ['Asha', 'Kabir'],
        });
        book = await all.thing(id, 'book', {
          'kind': 'flight',
          'title': 'AI 101',
          'from': 'DEL',
          'to': 'BOM',
          'day': first,
          'time': 400,
          'code': 'Q7XK2M',
        });
        await all.thing(
          id,
          'pay',
          const Pay(id: '', amount: 1999.5, code: 'INR', what: 'Dinner for all of us').toJson(),
        );
      });
      await settle(t);
      expect(t.takeException(), isNull, reason: '/trips at $size');
      for (final (to, extra) in [
        ('/trips/new', null),
        ('/trips/new', id),
        ('/trips/stop', stop),
        ('/trips/fill', (id, 0)),
        ('/trips/bookings', id), //
        ('/trips/book', (id, book)), ('/trips/book', (id, '')), ('/trips/money', id), ('/trips/pay', (id, '')), //
        ('/trips/pack', id), ('/trips/country', _city),
      ]) {
        box.read(routerProvider).push(to, extra: extra);
        await settle(t);
        expect(t.takeException(), isNull, reason: '$to at $size');
        box.read(routerProvider).pop();
        await settle(t);
      }
    }
  });
}

class Row {
  Row(this.r);
  final dynamic r;
}
