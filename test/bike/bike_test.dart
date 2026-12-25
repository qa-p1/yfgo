import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/bike/record.dart';
import 'package:yfgo/bike/record_page.dart';
import 'package:yfgo/bike/sensors.dart';
import 'package:yfgo/core/bridge/api/files.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart' show Table, dbProvider;
import 'package:yfgo/core/lines.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/words/money.dart';
import 'package:yfgo/guide/drive_page.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/bikes.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';
import '../net.dart';

void main() {
  setUp(() => Voice.kept = []);
  tearDown(() => Voice.kept = null);

  group('sensors', () {
    test('a heart rate in one and in two bytes', () {
      expect(readHeart([0x00, 72]), 72);
      expect(readHeart([0x16, 143, 0, 4]), 143);
      expect(readHeart([0x01, 0x2C, 0x01]), 300);
      expect(readHeart([]), isNull);
      expect(readHeart([1, 9]), isNull);
    });

    test('power with everything before the crank', () {
      // Balance, torque, wheel and crank.
      final b = [0x35, 0, 0xFA, 0, 50, 1, 2, 1, 0, 0, 0, 9, 9, 100, 0, 0, 4];
      expect(readPower(b), (watts: 250, crank: (turns: 100, time: 1024)));
      expect(readPower([0, 0, 0xFF, 0xFF]).watts, 0, reason: 'less than nothing is nothing');
      expect(readPower([0x20, 0, 1, 0]).crank, isNull, reason: 'cut off');
    });

    test('turns of the crank also when the numbers start again', () {
      expect(turnsBetween((turns: 10, time: 0), (turns: 13, time: 2048)), 90);
      expect(turnsBetween((turns: 65535, time: 65000), (turns: 0, time: 488)), 60);
      expect(turnsBetween((turns: 5, time: 5), (turns: 5, time: 5)), isNull);
      expect(readCadence([3, 0, 0, 0, 0, 0, 0, 7, 0, 0, 4]), (turns: 7, time: 1024));
      expect(readCadence([1, 0, 0, 0, 0, 0, 0]), isNull);
    });
  });

  test('sums: kilometres, climb without the noise, splits', () {
    final s = Sums();
    Sample? last;
    final dice = math.Random(2);
    for (var i = 0; i <= 600; i++) {
      final x = Sample(
        goFrom(delhi, 90, i * 5),
        1000 + i,
        height: 200 + (i < 300 ? i * 0.2 : 60) + dice.nextDouble() * 2 - 1,
        speed: 5,
        heart: 140,
      );
      s.add(last, x);
      last = x;
    }
    expect(s.metres, closeTo(3000, 6));
    expect(s.splits, hasLength(greaterThanOrEqualTo(2)));
    expect(s.splits.first, closeTo(200, 2));
    expect(s.climb, closeTo(60, 6));
    expect(s.heart, 140);
    expect(s.mean, closeTo(5, 0.05));
  });

  test('a second in the journal and back, and half a line is no second', () {
    const s = Sample(
      (77.216701, 28.631502),
      1798100000,
      height: 215.4,
      speed: 6.2,
      heart: 131,
      power: 210,
      cadence: 88,
    );
    final r = Sample.read(s.write())!;
    expect(
      (r.at, r.when, r.height, r.speed, r.heart, r.power, r.cadence),
      (
        s.at, s.when, s.height, s.speed, s.heart, s.power, s.cadence, //
      ),
    );
    final text = s.write();
    for (var i = 0; i < text.lastIndexOf(','); i++) {
      expect(Sample.read(text.substring(0, i)), isNull);
    }
  });

  group('a ride', () {
    late double when;
    setUp(() => when = Clock.now().millisecondsSinceEpoch / 1000);

    Future<void> go(WidgetTester tester, dynamic box, Point from, double metres, {double speed = 6}) async {
      for (var m = 0.0; m <= metres; m += speed == 0 ? 1 : speed) {
        when += 1;
        box
            .read(meProvider.notifier)
            .hear(Here(speed == 0 ? from : goFrom(from, 90, m), when: when, off: 5, speed: speed, height: 200));
      }
      await settle(tester, rounds: 3);
    }

    testWidgets('is recorded, waits at a stand, survives the end of the app, and is kept with its file', (
      tester,
    ) async {
      final box = await pumpApp(tester, route: '/record');
      await tester.tap(find.text('Record').last);
      // It begins when its first line is on the disk, which takes longer on a slow machine.
      await untilTrue(tester, () => box.read(recordProvider).now == Recording.on);
      final n = box.read(recordProvider.notifier);
      await go(tester, box, delhi, 1200);
      final end = goFrom(delhi, 90, 1200);
      final rode = n.sums.moving;
      await go(tester, box, end, 60, speed: 0);
      expect(box.read(recordProvider).now, Recording.still);
      expect(find.text('You stand. It goes on when you move.'), findsOneWidget);
      expect(n.sums.moving, lessThan(rode + 14));
      await go(tester, box, goFrom(end, 90, 20), 600);
      expect(box.read(recordProvider).now, Recording.on);
      expect(n.sums.metres, closeTo(1780, 40));
      expect(n.sums.splits, hasLength(1));

      // The app goes away without a word. Another one reads what is on the disk.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      final lines = Record.journal.readAsLinesSync();
      expect(lines.length, greaterThan(250));
      Record.journal.writeAsStringSync('\n77.21,28', mode: FileMode.append);
      box.invalidate(recordProvider);
      box.read(recordProvider.notifier).goOn().ignore();
      await settle(tester, rounds: 24);
      final again = box.read(recordProvider.notifier);
      expect(box.read(recordProvider).now, Recording.held);
      expect(again.sums.metres, closeTo(1780, 40));

      await tester.tap(find.text('Finish'));
      await settle(tester, rounds: 30);
      expect(Record.journal.existsSync(), isFalse);
      late dynamic row;
      await tester.runAsync(() async => row = (await box.read(dbProvider).all(Table.tracks)).single);
      expect(row['metres'], closeTo(1780, 40));
      expect(unpackLine(row['line'] as String), hasLength(greaterThan(250)));
      expect(find.text('Go this way again'), findsOneWidget);
      await tester.runAsync(() async {
        final l = await YfLayer.open(path: '${Record.tracks.path}/${row['file']}', name: '');
        expect((await l.steps(line: 0)).length, 2, reason: 'a part before the stand and one after');
      });
      expect(tester.takeException(), isNull);
      await tester.tap(find.bySemanticsLabel('Remove this recording'));
      await settle(tester);
      await tester.runAsync(() async => expect(await box.read(dbProvider).all(Table.tracks), isEmpty));
    });

    testWidgets('leads back the way one came', (tester) async {
      final box = await pumpApp(tester, route: '/record');
      await tester.tap(find.text('Record').last);
      await settle(tester);
      // Along the Radial Road as it lies on the map.
      final line = [
        for (final m in RegExp(
          'lat="([-0-9.]+)" lon="([-0-9.]+)"',
        ).allMatches(File('test/data/drives/gate.gpx').readAsStringSync()))
          (double.parse(m[2]!), double.parse(m[1]!)),
      ];
      for (final p in line.take(40)) {
        when += 3;
        box.read(meProvider.notifier).hear(Here(p, when: when, off: 5, speed: 5));
      }
      await settle(tester);
      await tester.tap(find.text('Way back'));
      await settle(tester, rounds: 24);
      expect(find.byType(DrivePage), findsOneWidget);
      box.read(recordProvider.notifier).drop().ignore();
      await settle(tester);
    });

    testWidgets('one that is too short is not kept, and throwing away asks once', (tester) async {
      final box = await pumpApp(tester, route: '/record');
      await tester.tap(find.text('Record').last);
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Throw it away'));
      await settle(tester, rounds: 3);
      await tester.tap(find.text('Keep it'));
      await settle(tester, rounds: 3);
      expect(box.read(recordProvider).now, Recording.on);
      await tester.tap(find.text('Hold'));
      await settle(tester, rounds: 3);
      await tester.tap(find.text('Finish'));
      await settle(tester);
      expect(box.read(recordProvider).now, Recording.off);
      expect(find.byType(RecordPage), findsOneWidget);
    });
  });

  group('shared bikes', () {
    test('the answer of Transitous', () {
      final l = SharedBikes.readRentals({
        'providers': [
          {'id': 'v', 'name': 'Vélib'},
        ],
        'stations': [
          {
            'providerId': 'v', 'name': 'Rue de Rivoli', 'lat': 48.856, 'lon': 2.352, 'isRenting': true, //
            'numVehiclesAvailable': 7, 'vehicleDocksAvailable': {'a': 3, 'b': 2}, 'formFactors': ['BICYCLE'],
          },
          {
            'providerId': 'v',
            'name': 'Cars',
            'lat': 48.8,
            'lon': 2.3,
            'formFactors': ['CAR'],
          },
        ],
        'vehicles': [
          {'providerId': 'x', 'lat': 48.857, 'lon': 2.353, 'formFactor': 'BICYCLE', 'isReserved': false},
          {'providerId': 'x', 'lat': 48.857, 'lon': 2.353, 'formFactor': 'BICYCLE', 'isReserved': true},
        ],
      }, 5);
      expect(l, hasLength(2));
      expect((l.first.name, l.first.bikes, l.first.docks, l.first.by), ('Rue de Rivoli', 7, 5, 'Vélib'));
      expect(l.last.single, isTrue);
      expect(SharedBikes.readRentals('<html>', 5), isEmpty);
    });

    test('the lists of a city, old and new', () {
      const csv =
          'Country Code,Name,Location,System ID,URL,Auto-Discovery URL\n'
          'IN,"Smart, Bike","New Delhi, IN",sb,https://a.example,https://a.example/gbfs.json\n'
          'IN,Other,Pune,o,https://b.example,https://b.example/gbfs.json\n'
          'US,Delhi Bikes,Delhi,d,https://c.example,https://c.example/gbfs.json\n';
      final l = SharedBikes.systemsOf(csv, 'IN', {'New Delhi', 'Delhi'});
      expect(l.single.$1, 'Smart, Bike');
      Map<String, Object> feeds(String a) => {
        'feeds': [
          {'name': 'station_status', 'url': 'https://$a/s'},
        ],
      };
      expect(
        SharedBikes.feedsOf({
          'data': {'en': feeds('a')},
        })['station_status'],
        Uri.parse('https://a/s'),
      );
      expect(SharedBikes.feedsOf({'data': feeds('b')})['station_status'], Uri.parse('https://b/s'));
      final s = SharedBikes.readStations(
        'x',
        {
          'data': {
            'stations': [
              {
                'station_id': '1',
                'name': [
                  {'text': 'Gate', 'language': 'en'},
                ],
                'lat': 28.6,
                'lon': 77.2,
              },
              {'station_id': 2, 'name': 'Park', 'lat': 28.6, 'lon': 77.2},
            ],
          },
        },
        {
          'data': {
            'stations': [
              {
                'station_id': '1',
                'num_vehicles_available': 4,
                'num_docks_available': 1,
                'is_renting': true,
                'last_reported': '2026-12-24T10:00:00Z',
              },
              {
                'station_id': 2,
                'num_bikes_available': 0,
                'is_renting': 0,
                'is_installed': 1,
                'last_reported': 1798100000,
              },
            ],
          },
        },
      );
      expect((s[0].name, s[0].bikes, s[0].docks, s[0].rents), ('Gate', 4, 1, true));
      expect((s[1].name, s[1].bikes, s[1].docks, s[1].rents, s[1].when), ('Park', 0, null, false, 1798100000));
    });

    testWidgets('Transitous knows none, so the city is asked; a tap leads there', (tester) async {
      final net = FakeNet({
        'api.transitous.org': {'stations': <Object>[], 'vehicles': <Object>[]},
        'raw.githubusercontent.com': 'Country Code,Name,Location,System ID,URL,Auto-Discovery URL\nIN,SmartBike,New Delhi,sb,x,https://a.example/gbfs.json\n',
        'a.example/gbfs.json': {
          'data': {
            'en': {
              'feeds': [
                {'name': 'station_information', 'url': 'https://a.example/i'},
                {'name': 'station_status', 'url': 'https://a.example/s'},
              ],
            },
          },
        },
        'a.example/i': {
          'data': {
            'stations': [
              {'station_id': '1', 'name': 'Regal', 'lat': 28.6306, 'lon': 77.2166},
            ],
          },
        },
        'a.example/s': {
          'data': {
            'stations': [
              {
                'station_id': '1',
                'num_bikes_available': 6,
                'num_docks_available': 9,
                'is_renting': 1,
                'is_returning': 1,
                'is_installed': 1,
                'last_reported': Clock.unix,
              },
            ],
          },
        },
      });
      final box = await pumpApp(tester, overrides: [net.override]);
      box.read(settingsProvider.notifier).put(countrySetting, 'IN');
      box.read(routerProvider).push('/bikes');
      await until(tester, find.text('Regal'));
      expect(find.textContaining('6 bikes, 9 free docks'), findsOneWidget);
      await tester.tap(find.text('Bring it back'));
      await settle(tester, rounds: 4);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('four riders, each with another way', (tester) async {
    final box = await pumpApp(tester, route: '/bike');
    await tester.tap(find.text('Mountain'));
    await settle(tester);
    expect(box.read(settingsProvider.notifier).get(bikeSetting), 'mountainBike');
    expect(tester.takeException(), isNull);
  });

  testWidgets('every page holds with the largest words on the smallest phone, and on a computer', (tester) async {
    for (final (size, words) in [(const Size(320, 568), 1.6), (const Size(1280, 820), 1.0)]) {
      final box = await pumpApp(tester, size: size, words: words, overrides: [FakeNet().override]);
      for (final page in ['/bike', '/bikes', '/record', '/sensors']) {
        box.read(routerProvider).push(page);
        await settle(tester, rounds: 14);
        expect(tester.takeException(), isNull, reason: '$page $size');
        box.read(routerProvider).pop();
        await settle(tester, rounds: 4);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
