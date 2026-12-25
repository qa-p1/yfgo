import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/visits.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/photo_place.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/diary/diary.dart';
import 'package:yfgo/diary/find_page.dart';
import 'package:yfgo/diary/fog_page.dart';
import 'package:yfgo/diary/lock.dart';
import 'package:yfgo/diary/photos_page.dart';
import 'package:yfgo/diary/timeline.dart';
import 'package:yfgo/diary/year_page.dart';
import 'package:yfgo/map/yf_map.dart';

import '../app.dart';
import '../net.dart';

/// A made up day in Delhi: at home, a walk to a cafe, an hour there, and back.
List<Seen> day(DateTime d) {
  final t = d.millisecondsSinceEpoch / 1000, out = <Seen>[], cafe = goFrom(delhi, 60, 1400);
  for (var m = 0; m < 120; m += 5) {
    out.add(Seen(delhi, t + 8 * 3600 + m * 60, off: 15, height: 215));
  }
  for (var i = 0; i <= 28; i++) {
    out.add(Seen(goFrom(delhi, 60, i * 50), t + 10 * 3600 + i * 40, off: 10, speed: 1.25, height: 216));
  }
  for (var m = 20; m < 90; m += 5) {
    out.add(Seen(cafe, t + 10 * 3600 + m * 60, off: 15));
  }
  for (var i = 0; i <= 28; i++) {
    out.add(Seen(goFrom(delhi, 60, 1400 - i * 50), t + 11.5 * 3600 + i * 40, off: 10, speed: 1.25));
  }
  for (var m = 0; m < 60; m += 5) {
    out.add(Seen(delhi, t + 12 * 3600 + m * 60, off: 15));
  }
  return out;
}

/// The smallest photo that says where and when.
Uint8List photo({bool big = false, String lat = 'N', String lon = 'E'}) {
  final e = big ? Endian.big : Endian.little, d = ByteData(400);
  void entry(int at, int tag, int type, int count, int value) => d
    ..setUint16(at, tag, e)
    ..setUint16(at + 2, type, e)
    ..setUint32(at + 4, count, e)
    ..setUint32(at + 8, value, e);
  d
    ..setUint16(0, big ? 0x4d4d : 0x4949)
    ..setUint16(2, 42, e)
    ..setUint32(4, 8, e)
    ..setUint16(8, 2, e);
  entry(10, 0x8769, 4, 1, 60);
  entry(22, 0x8825, 4, 1, 100);
  d.setUint16(60, 1, e);
  entry(62, 0x9003, 2, 20, 300);
  d.setUint16(100, 4, e);
  entry(102, 1, 2, 2, 0);
  d.setUint8(110, lat.codeUnitAt(0));
  entry(114, 2, 5, 3, 200);
  entry(126, 3, 2, 2, 0);
  d.setUint8(134, lon.codeUnitAt(0));
  entry(138, 4, 5, 3, 224);
  for (final (i, (a, b)) in const [(28, 1), (37, 1), (5340, 100), (77, 1), (13, 1), (12, 100)].indexed) {
    d
      ..setUint32(200 + i * 8, a, e)
      ..setUint32(204 + i * 8, b, e);
  }
  for (final (i, c) in '2026:03:14 19:20:00'.codeUnits.indexed) {
    d.setUint8(300 + i, c);
  }
  return Uint8List.fromList([0xff, 0xd8, 0xff, 0xe1, 0, 0, ...'Exif'.codeUnits, 0, 0, ...d.buffer.asUint8List()]);
}

void main() {
  test('photos say where and when, with both orders of bytes, and nonsense says nothing', () {
    for (final big in [false, true]) {
      final p = photoPlace(photo(big: big));
      expect(p.at!.$2, closeTo(28 + 37 / 60 + 53.4 / 3600, 1e-6));
      expect(p.at!.$1, closeTo(77 + 13 / 60 + 0.12 / 3600, 1e-6));
      expect(p.when, DateTime(2026, 3, 14, 19, 20));
    }
    expect(photoPlace(photo(lat: 'S', lon: 'W')).at!.$1, lessThan(0));
    final whole = photo();
    for (var n = 0; n < whole.length; n += 7) {
      photoPlace(Uint8List.sublistView(whole, 0, n)); // cut off anywhere it must not throw
    }
    expect(photoPlace(Uint8List(0)).at, isNull);
  });

  test('a line of the file is read back, and a broken one is left out', () {
    const s = Seen((77.2167, 28.6315), 1766650000.5, off: 12, speed: 1.3, height: 215);
    final b = Seen.read(s.write())!;
    expect((b.at, b.when, b.off, b.speed, b.height), (s.at, s.when, s.off, s.speed, s.height));
    for (final x in ['', '77', '77,28', 'a,b,c', '500,1,1', '77.2,28.6,']) {
      expect(Seen.read(x), isNull, reason: x);
    }
  });

  test('forgetting takes it out of the file itself', () async {
    final folder = Directory.systemTemp.createTempSync('diary');
    addTearDown(() => folder.deleteSync(recursive: true));
    final f = DiaryFiles(folder), d = day(DateTime(2026, 3, 14));
    await f.add(d);
    await f.add(day(DateTime(2026, 3, 15)));
    expect(await f.days(), ['2026-03-15', '2026-03-14']);
    expect((await f.read('2026-03-14')).length, d.length);
    final from = d.first.when, cut = from + 3600;
    await f.forget('2026-03-14', (s) => s.when < cut);
    expect((await f.read('2026-03-14')).every((s) => s.when >= cut), isTrue);
    expect(File('${folder.path}/2026-03-14.csv').readAsStringSync(), isNot(contains(from.toStringAsFixed(1))));
    await f.forget('2026-03-14', (_) => true);
    expect(await f.days(), ['2026-03-15']);
    await f.forgetAll();
    expect(folder.listSync(), isEmpty);
  });

  group('Google Timeline', () {
    test('the file of an Android phone', () {
      final l = readTimeline(
        jsonEncode({
          'semanticSegments': [
            {
              'startTime': '2026-03-14T10:00:00.000+05:30',
              'endTime': '2026-03-14T11:00:00.000+05:30',
              'visit': {
                'topCandidate': {
                  'placeLocation': {'latLng': '28.6315°, 77.2167°'},
                },
              },
            },
            {
              'startTime': '2026-03-14T11:00:00.000+05:30',
              'endTime': '2026-03-14T13:00:00.000+05:30',
              'timelinePath': [
                {'point': '28.6320°, 77.2200°', 'time': '2026-03-14T11:10:00.000+05:30'},
                {'point': 'nonsense', 'time': '2026-03-14T11:20:00.000+05:30'},
              ],
            },
          ],
          'rawSignals': [
            {
              'position': {
                'LatLng': '28.64°, 77.21°',
                'accuracyMeters': 13,
                'timestamp': '2026-03-14T14:00:00.000+05:30',
              },
            },
          ],
        }),
      );
      expect(l.length, 7 + 1 + 1);
      expect(l.first.at, (77.2167, 28.6315));
      expect(l.last.at, (77.21, 28.64));
    });

    test('the file of an iPhone', () {
      final l = readTimeline(
        jsonEncode([
          {
            'startTime': '2026-03-14T10:00:00.000+05:30',
            'endTime': '2026-03-14T10:20:00.000+05:30',
            'visit': {
              'topCandidate': {'placeLocation': 'geo:28.6315,77.2167'},
            },
          },
          {
            'startTime': '2026-03-14T10:20:00.000+05:30',
            'endTime': '2026-03-14T12:20:00.000+05:30',
            'timelinePath': [
              {'point': 'geo:28.6400,77.2200', 'durationMinutesOffsetFromStartTime': '30'},
            ],
          },
          {
            'startTime': '2026-03-14T12:20:00.000+05:30',
            'endTime': '2026-03-14T12:40:00.000+05:30',
            'activity': {'start': 'geo:28.6400,77.2200', 'end': 'geo:28.6500,77.2300'},
          },
        ]),
      );
      expect(l.length, 3 + 1 + 2);
      expect(l[3].when - l.first.when, 50 * 60);
    });

    test('the files of Takeout, and files that are none', () {
      final l = readTimeline(
        jsonEncode({
          'locations': [
            {'latitudeE7': 286315000, 'longitudeE7': 772167000, 'accuracy': 20, 'timestamp': '2020-03-14T10:00:00Z'},
            {'latitudeE7': 286315000, 'longitudeE7': 772167000, 'accuracy': 5000, 'timestampMs': '1584180000000'},
          ],
          'timelineObjects': [
            {
              'placeVisit': {
                'location': {'latitudeE7': 286400000, 'longitudeE7': 772200000},
                'duration': {'startTimestamp': '2020-03-15T10:00:00Z', 'endTimestamp': '2020-03-15T10:30:00Z'},
              },
            },
            {
              'activitySegment': {
                'startLocation': {'latitudeE7': 286400000, 'longitudeE7': 772200000},
                'endLocation': {'latitudeE7': 286500000, 'longitudeE7': 772300000},
                'duration': {'startTimestampMs': '1584268200000', 'endTimestampMs': '1584270000000'},
                'waypointPath': {
                  'waypoints': [
                    {'latE7': 286450000, 'lngE7': 772250000},
                  ],
                },
              },
            },
          ],
        }),
      );
      expect(l.length, 1 + 4 + 3);
      for (final x in ['', '{}', '[]', '[1,"a",null]', '{"semanticSegments":[{"visit":3}]}', 'hello']) {
        expect(readTimeline(x), isEmpty, reason: x);
      }
    });
  });

  test('a question in words finds the visit', () {
    const s = Spot(at: delhi, name: 'Cafe Mocha', kind: 'cafe', area: 'Jaipur');
    final x = wordsOfVisit(s, '2026-03-14', 19, kind: 'Cafe');
    expect(asksFor('Where did I eat in Jaipur in March?', x), isTrue);
    expect(asksFor('that evening in Jaipur', x), isTrue);
    expect(asksFor('where did I eat in Delhi', x), isFalse);
    expect(asksFor('', x), isTrue);
  });

  test('of the places around the likeliest is taken', () {
    Spot s(String n, String k) => Spot(at: delhi, name: n, kind: k);
    expect(likeliest([(s('Cash', 'atm'), 1, 0), (s('Mocha', 'cafe'), 12, 0.3)], 60)!.name, 'Mocha');
    expect(likeliest([(s('Far', 'cafe'), 69, 0)], 60), isNull);
    expect(likeliest([], 60), isNull);
  });

  test('fog is not lifted by a jump', () {
    final a = [for (var i = 0; i < 5; i++) Seen(goFrom(delhi, 0, i * 50), 1000.0 + i * 40)];
    final b = [for (var i = 0; i < 5; i++) Seen(goFrom(delhi, 0, 9000 + i * 50), 2000.0 + i * 40)];
    expect(linesOf([...a, ...b]).length, 2);
    expect(whereAt(a, DateTime.fromMillisecondsSinceEpoch(1100 * 1000)), isNotNull);
    expect(whereAt(a, DateTime.fromMillisecondsSinceEpoch(9100 * 1000)), isNull);
  });

  final today = moment(Clock.unix), d1 = DateTime(today.year, today.month, today.day - 1);
  Future<ProviderContainer> open(WidgetTester t, String route) async {
    final box = await pumpApp(t, route: route, size: const Size(390, 2000), overrides: [FakeNet().override]);
    await t.runAsync(() async {
      await box.read(diaryFilesProvider).forgetAll();
      await box.read(dbProvider).forget(Table.visits);
      await box.read(diaryProvider.notifier).bring(day(d1));
    });
    await settle(t);
    return box;
  }

  testWidgets('diary-1, 8: a day with its places and times, and an hour that is forgotten', (t) async {
    final box = await open(t, '/diary');
    expect(find.text('Switch the diary on'), findsOneWidget, reason: 'off until it is switched on');
    await t.tap(find.bySemanticsLabel('The day before'));
    await until(t, find.textContaining('on foot'));
    expect(find.textContaining('Walked'), findsNWidgets(2));
    expect(box.read(mapProvider).drawn['lines'], isNotNull);
    await t.tap(find.text('2').first);
    await settle(t);
    await t.tap(find.textContaining('Forget').first);
    await settle(t);
    final left = await t.runAsync(
      () => box.read(diaryDayProvider(dayOf(d1.millisecondsSinceEpoch ~/ 1000 + 43200)).future),
    );
    expect(
      left!.visits.any((v) => metresBetween((v.lon, v.lat), goFrom(delhi, 60, 1400)) < 100 && v.to - v.from > 1800),
      isFalse,
    );
  });

  testWidgets('diary-2, 3: the walk lifts the fog and counts the streets', (t) async {
    final box = await open(t, '/diary/fog');
    await until(t, find.textContaining('of the streets within'));
    final fog = await t.runAsync(() => box.read(fogProvider.future));
    expect(fog!.has(lon: delhi.$1, lat: delhi.$2), isTrue);
    final far = goFrom(delhi, 240, 900);
    expect(fog.has(lon: far.$1, lat: far.$2), isFalse);
    expect(box.read(mapProvider).drawn['fog'], isNotNull);
  });

  testWidgets('diary-4, 9: the year adds up', (t) async {
    final box = await open(t, '/diary/year');
    await until(t, find.textContaining('The longest walk'));
    final l = await t.runAsync(() => box.read(yearProvider('${d1.year}').future));
    expect(l!.single.walked, closeTo(2800, 250));
    expect(l.single.parts.where((p) => p.trip?.by == YfMovedBy.walk).length, 2);
  });

  testWidgets('diary-6: a question finds the visit, and a tap opens its day', (t) async {
    await open(t, '/diary/find');
    await until(t, find.textContaining(', 10:'));
    await t.enterText(find.byType(EditableText), 'where was I in the ${d1.weekday == 6 ? 'saturday' : 'morning'}');
    await settle(t);
    expect(find.textContaining(', 08:'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'zebra');
    await settle(t);
    expect(find.text('No visit fits these words.'), findsOneWidget);
  });

  testWidgets('private-5: a lock asks for the number, and too many wrong ones wait', (t) async {
    final box = await open(t, '/diary');
    final lock = box.read(diaryLockProvider.notifier)..set('4711');
    expect('${box.read(settingsProvider)}', isNot(contains('4711')));
    box.invalidate(diaryLockProvider);
    await settle(t);
    expect(find.text('Your number'), findsOneWidget);
    expect(box.read(diaryLockProvider.notifier).open('0000'), isFalse);
    expect(box.read(diaryLockProvider.notifier).open('4711'), isTrue);
    await settle(t);
    expect(find.text('Your number'), findsNothing);
    for (var i = 0; i < 5; i++) {
      box.read(diaryLockProvider.notifier).open('1');
    }
    expect(box.read(diaryLockProvider.notifier).open('4711'), isFalse);
    lock.take();
  });

  testWidgets('every page of the diary opens on the smallest phone with large words', (t) async {
    for (final r in ['/diary', '/diary/find', '/diary/fog', '/diary/year', '/diary/photos', '/diary/more']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
