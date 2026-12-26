import 'dart:io';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/stop.dart';
import 'package:yfgo/core/bridge/api/transit.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart' show Table, dbProvider;
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/knock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/ui/code_view.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/map/hands.dart' show MapTap;
import 'package:yfgo/router.dart';
import 'package:yfgo/transit/departures_page.dart';
import 'package:yfgo/transit/ride_page.dart';
import 'package:yfgo/transit/riding.dart';
import 'package:yfgo/transit/tickets.dart';
import 'package:yfgo/world/rides.dart';

import '../app.dart';
import '../net.dart';

const khan = Spot(at: (77.2285, 28.6027), name: 'Khan Market', kind: 'metro', source: 'you');
const _yellow = YfRideVehicle(line: 'Yellow', long: '', class_: YfClass.metro, agency: '');

void main() {
  setUp(() {
    Voice.kept = [];
    Knock.kept = [];
    Tell.kept = [];
  });
  tearDown(() {
    Voice.kept = null;
    Knock.kept = null;
    Tell.kept = null;
  });

  /// Nine in the morning in Delhi, on a day of the test timetable.
  void morning() {
    final t = DateTime.utc(2027, 1, 6, 3, 30);
    Clock.now = () => t;
    addTearDown(() => Clock.now = DateTime.now);
  }

  group('what one still catches', () {
    Departure d(int when, String sign, {bool cancelled = false}) =>
        Departure(vehicle: _yellow, sign: sign, when: when, cancelled: cancelled);

    test('is on top, and those that left are gone', () {
      final b = Board(
        id: 'a',
        name: 'A',
        at: delhi,
        metres: 400, //
        leaves: [
          d(900, 'North'),
          d(1100, 'North'),
          d(1500, 'North'),
          d(1450, 'South', cancelled: true),
          d(1700, 'South'),
        ],
      );
      final walk = walkTo(400), l = byDirection(b, 1000, walk);
      expect(walk, closeTo(391, 2));
      expect(l.map((x) => x.first.sign), ['North', 'South']);
      expect(l.first.all.map((x) => x.when), [1100, 1500]);
      expect(l.first.caught(1000, walk)!.when, 1500);
      expect(l.last.caught(1000, walk)!.when, 1700, reason: 'a cancelled one is not caught');
    });

    test('names of gates', () {
      expect(RideFinder.gateName('Rajiv Chowk Metro Gate No 6'), '6');
      expect(RideFinder.gateName('Exit B2'), 'B2');
      expect(RideFinder.gateName('Hauptausgang'), 'Hauptausgang');
    });
  });

  testWidgets('offline the saved timetable tells what leaves, and the first and the last', (tester) async {
    morning();
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    box.read(routerProvider).push('/departures');
    await until(tester, find.text('Rajiv Chowk'));
    expect(find.text('Jor Bagh'), findsWidgets);
    expect(find.text('every 5 min'), findsWidgets);
    expect(find.textContaining('First '), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live times of Transitous: late, the caught one, and which is over', (tester) async {
    final now = Clock.unix;
    String iso(int s) => DateTime.fromMillisecondsSinceEpoch((now + s) * 1000, isUtc: true).toIso8601String();
    Map<String, Object> leave(int plan, int real, String sign) => {
      'place': {
        'name': 'Rajiv Chowk', 'stopId': 'x', 'lat': 28.6328, 'lon': 77.2197, //
        'departure': iso(real), 'scheduledDeparture': iso(plan), 'track': '2',
      },
      'mode': 'SUBWAY', 'realTime': true, 'headsign': sign, 'displayName': 'YL', 'routeColor': 'FFC20E', //
    };
    final net = FakeNet({
      'api.transitous.org/api/v1/map/stops': [
        {'name': 'Rajiv Chowk', 'stopId': 'x', 'lat': 28.6328, 'lon': 77.2197},
      ],
      'api.transitous.org/api/v1/stoptimes': {
        'stopTimes': [leave(60, 60, 'Badli'), leave(600, 780, 'Badli')],
      },
    });
    final box = await pumpApp(tester, overrides: [net.override]);
    box.read(routerProvider).push('/departures');
    await until(tester, find.text('Badli'));
    expect(find.textContaining('live, 3 min late'), findsOneWidget);
    expect(find.textContaining('Transitous'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a city without a timetable: the lines of the map lead by metro, offline, and say that nobody knows the minutes',
    (tester) async {
      morning();
      final box = await pumpApp(tester, region: false);
      box.read(settingsProvider.notifier).put(onlyOffline, true);
      final f = box.read(rideFinderProvider);
      await tester.runAsync(() async {
        for (final (from, to, line, few, many) in const [
          // Rajiv Chowk to Hauz Khas, MG Road to Majestic, Ghatkopar to Andheri.
          ((77.2197, 28.6328), (77.2066, 28.5433), 'Yellow Line', 12, 40),
          ((77.6068, 12.9755), (77.5729, 12.9757), 'Purple Line', 4, 25),
          ((72.9080, 19.0866), (72.8464, 19.1206), 'Line 1', 10, 40),
        ]) {
          final l = await f.find(f.ask(from, to), YfStop()), r = l.first;
          final said = r.rides.map((p) => '${p.vehicle!.line} ${p.vehicle!.long}').join(' ');
          expect(said.toLowerCase(), contains(line.toLowerCase()));
          expect(r.guessed, isTrue);
          expect(r.rides.fold(0, (s, p) => s + p.arrive - p.leave) / 60, inInclusiveRange(few, many), reason: said);
        }
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('the metro map: two taps give the way, offline', (tester) async {
    morning();
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    box.read(routerProvider).push('/metro');
    await until(tester, find.textContaining('Tap another station'));
    // The map of a test is a plain field: the page is asked as the map asks it.
    final page = tester.state(find.byWidgetPredicate((x) => '${x.runtimeType}' == 'MetroPage')) as dynamic;
    expect(page.onMapTap(MapTap(khan.at, Offset.zero)), isTrue);
    expect(page.onMapTap(const MapTap((77.19, 28.60), Offset.zero)), isFalse, reason: 'far from any station');
    await until(tester, find.text('Khan Market'));
    await until(tester, find.textContaining('Violet Line to Khan Market'));
    expect(find.textContaining('First train'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a ride from Rajiv Chowk to Khan Market: it wakes at each stop where one gets off', (tester) async {
    morning();
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    late Ride r;
    await tester.runAsync(() async {
      final f = box.read(rideFinderProvider);
      r = (await f.find(f.ask(delhi, khan.at, when: Clock.unix), YfStop())).firstWhere((r) => r.changes == 1);
    });
    box.read(routerProvider).push('/ride', extra: (r, khan));
    await settle(tester);
    final n = box.read(ridingProvider.notifier);
    expect(find.text('Go to Rajiv Chowk'), findsOneWidget);
    expect(Tell.kept!.where((k) => k.$1 == TellId.stop).single.$2, r.rides.first.stops.last.come - 120);
    final rang = <String>[];
    for (var t = r.leave.toDouble(); t < r.arrive + 400; t += 1) {
      n.tick(t);
      final v = box.read(ridingProvider);
      if (v!.ringing.isNotEmpty) {
        rang.add(v.ringing);
        n.awake();
      }
      if (v.arrived) break;
    }
    expect(rang, ['Central Secretariat', 'Khan Market']);
    expect(Voice.kept, contains('ring'));
    expect(Knock.kept!.length, greaterThanOrEqualTo(2));
    await settle(tester);
    expect(find.text('You are there'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(box.read(ridingProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it rings on any page, "I am awake" ends it, and a killed app goes on', (tester) async {
    morning();
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    late Ride r;
    await tester.runAsync(() async {
      final f = box.read(rideFinderProvider);
      r = (await f.find(f.ask(delhi, khan.at, when: Clock.unix), YfStop())).firstWhere((r) => r.changes == 1);
    });
    final n = box.read(ridingProvider.notifier);
    n.start(r, khan).ignore();
    await settle(tester);
    n.board();
    await settle(tester);
    expect(Folder.file('ride/now.json').existsSync(), isTrue);
    Folder.file('ride/now.json').setLastModifiedSync(Clock.now());

    box.invalidate(ridingProvider);
    final again = box.read(ridingProvider.notifier);
    again.goOn().ignore();
    await settle(tester);
    expect(box.read(ridingProvider)!.part, r.parts.indexOf(r.rides.first));
    expect(box.read(ridingProvider)!.aboard, isTrue);
    expect(find.byType(RidePage), findsNothing);
    again.tick(Clock.unix + r.rides.first.stops.last.come - r.rides.first.leave - 100);
    await settle(tester);
    expect(find.byType(RidePage), findsOneWidget);
    expect(find.text('Get off soon'), findsOneWidget);
    await tester.tap(find.text('I am awake'));
    await settle(tester);
    expect(find.text('Get off soon'), findsNothing);
    again.stop().ignore();
    await settle(tester);
  });

  testWidgets('without a timetable the distance wakes', (tester) async {
    final box = await pumpApp(tester);
    final n = box.read(ridingProvider.notifier), me = box.read(meProvider.notifier);
    n.wakeAt(khan).ignore();
    await settle(tester);
    void at(double lat) {
      final now = Clock.now().millisecondsSinceEpoch / 1000;
      me.hear(Here((khan.at.$1, lat), when: now, off: 10, speed: 15));
      n.tick();
    }

    at(28.63);
    expect(box.read(ridingProvider)!.ringing, isEmpty);
    at(28.618); // 1.7 km at 15 m/s are less than two minutes
    expect(box.read(ridingProvider)!.ringing, 'Khan Market');
    n.awake();
    await settle(tester);
    expect(box.read(ridingProvider), isNull);
  });

  testWidgets('a ticket is kept, comes up for its station, and can be brought back', (tester) async {
    final box = await pumpApp(tester);
    box.read(routerProvider).push('/tickets/add', extra: ('Rajiv Chowk', const (77.21931, 28.63271)));
    await settle(tester);
    await tester.enterText(find.byType(YfField).last, 'DMRC-12345');
    await settle(tester, rounds: 3);
    expect(find.byType(CodeView), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await settle(tester);
    box.read(routerProvider).push('/tickets');
    await until(tester, find.text('From Rajiv Chowk'));
    await tester.tap(find.text('From Rajiv Chowk'));
    await settle(tester);
    expect(find.byType(CodeView), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove this ticket'));
    await settle(tester);
    await tester.runAsync(() async => expect(await box.read(dbProvider).all(Table.tickets), isEmpty));
    await until(tester, find.text('Undo').hitTestable()); // it slides in
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 50));
    await settle(tester);
    await tester.runAsync(() async => expect(await box.read(dbProvider).all(Table.tickets), hasLength(1)));
  });

  test('the ticket for a gate: this station and today first', () {
    final day = Clock.unix - Clock.unix % 86400;
    final l = [
      const Ticket(id: '1', name: 'always'),
      const Ticket(id: '2', name: 'here', station: 'Rajiv Chowk'),
      Ticket(id: '3', name: 'today', day: day),
      Ticket(id: '4', name: 'old', day: day - 5 * 86400),
      Ticket(id: '5', name: 'next week', day: day + 7 * 86400, station: 'Rajiv Chowk'),
    ];
    expect(ticketFor(l, station: 'Rajiv Chowk')!.name, 'here');
    expect(ticketFor(l, station: 'Janpath')!.name, 'today');
    expect(ticketFor([l[3], l[4]], station: 'Rajiv Chowk'), isNull);
    expect(ticketFor([]), isNull);
  }, skip: Platform.isWindows);

  testWidgets('every page holds with the largest words on the smallest phone, and on a computer', (tester) async {
    for (final (size, words) in [(const Size(320, 568), 1.6), (const Size(1280, 820), 1.0)]) {
      final box = await pumpApp(tester, size: size, words: words);
      box.read(settingsProvider.notifier).put(onlyOffline, true);
      late Ride r;
      await tester.runAsync(() async {
        final f = box.read(rideFinderProvider);
        final when = DateTime.utc(2027, 1, 6, 3, 30).millisecondsSinceEpoch ~/ 1000;
        r = (await f.find(f.ask(delhi, khan.at, when: when), YfStop())).first;
      });
      for (final (page, extra) in <(String, Object?)>[
        ('/departures', null),
        ('/metro', null),
        ('/wake', null),
        ('/ride', null),
        ('/ride', (r, khan)),
        ('/tickets', null),
        ('/tickets/add', null),
        ('/tickets/show', const Ticket(id: 'x', name: 'A ticket with a long name of a railway', code: 'abc')),
      ]) {
        box.read(routerProvider).push(page, extra: extra);
        await settle(tester, rounds: 12);
        expect(tester.takeException(), isNull, reason: '$page $size');
        box.read(routerProvider).pop();
        await settle(tester, rounds: 4);
      }
      box.read(ridingProvider.notifier).stop().ignore();
      await settle(tester, rounds: 4);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
