import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/guide.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/bridge/api/stop.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/keys.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/weather.dart';
import 'package:yfgo/directions/directions_page.dart';
import 'package:yfgo/guide/guide_service.dart';
import 'package:yfgo/core/parked.dart';
import 'package:yfgo/guide/parking_page.dart';
import 'package:yfgo/guide/pause.dart';
import 'package:yfgo/guide/rain_page.dart';
import 'package:yfgo/guide/sounds.dart';
import 'package:yfgo/guide/traffic.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/guide/voices.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/regions.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';
import '../net.dart';

const khan = Spot(at: (77.2270, 28.6003), name: 'Khan Market', kind: 'market', source: 'you');

/// Two days of hours from the start of this one, with so much rain in each.
String weather(List<double> rain) {
  final from = Clock.unix ~/ 3600 * 3600;
  return jsonEncode({
    'hourly': {
      'time': [for (var i = 0; i < 48; i++) from + i * 3600],
      'precipitation': [for (var i = 0; i < 48; i++) i < rain.length ? rain[i] : 0],
      'weather_code': [for (var i = 0; i < 48; i++) 3],
    },
  });
}

void main() {
  setUp(() {
    Voice.kept = [];
    Tell.kept = [];
  });
  tearDown(() {
    Voice.kept = null;
    Tell.kept = null;
  });

  Future<Way> way(WidgetTester tester, dynamic box, Spot to) async {
    late Way l;
    await tester.runAsync(() async {
      l = (await (box.read(wayFinderProvider) as WayFinder).find(
        WayAsk(stops: [delhi, to.at], by: YfBy.car, most: 1),
        YfStop(),
      )).first;
    });
    return l;
  }

  group('rain', () {
    RainAt at(int when, double? mm) => RainAt(
      at: delhi,
      metres: 0,
      when: when,
      hour: mm == null ? null : WeatherHour(when: when, rain: mm),
    );
    String hour(int t) => '$t h';

    test('says in one sentence from where to where', () {
      expect(rainWords([at(1, 0), at(2, 0)], hour), 'It stays dry on the way.');
      expect(rainWords([at(1, 2), at(2, 1)], hour), 'It rains all the way.');
      expect(rainWords([at(1, 0), at(2, 1), at(3, 0)], hour), 'Some rain around 2 h.');
      expect(rainWords([at(1, 0), at(2, 1), at(3, 3), at(4, 0)], hour), 'Rain between 2 h and 3 h.');
      expect(rainWords([at(1, null), at(2, null)], hour), 'Nobody knows the weather that far ahead.');
    });

    testWidgets('the points of a way come in the order of time, and the page says what the forecast says', (
      tester,
    ) async {
      final net = FakeNet({
        'api.open-meteo.com': weather([1.4, 1.4, 1.4]),
        'air-quality-api': 404,
      });
      final box = await pumpApp(tester, overrides: [net.override]);
      final a = await way(tester, box, khan);
      final l = rainPoints(a, start: 1000);
      expect(l.first.when, 1000);
      expect(l.last.when, closeTo(1000 + a.seconds, 2));
      expect(l.last.metres, closeTo(a.metres, 1));
      for (var i = 1; i < l.length; i++) {
        expect(l[i].when, greaterThanOrEqualTo(l[i - 1].when));
      }
      box.read(routerProvider).push('/rain', extra: a);
      await until(tester, find.text('It rains all the way.'));
      expect(find.textContaining('Open-Meteo'), findsOneWidget);
      expect(net.asked.where((x) => x.uri.host == 'api.open-meteo.com'), hasLength(1), reason: 'one place of 10 km');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 21));
    });

    testWidgets('without a connection it says so and asks again', (tester) async {
      final net = FakeNet({'api.open-meteo.com': weather(const [])})..dead = true;
      final box = await pumpApp(tester, overrides: [net.override]);
      final a = await way(tester, box, khan);
      box.read(routerProvider).push('/rain', extra: a);
      await until(tester, find.text('Try again'));
      net.dead = false;
      await settle(tester); // the page has come in
      await tester.tap(find.text('Try again'));
      await until(tester, find.text('It stays dry on the way.'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 21));
    });
  });

  group('parking', () {
    YfPlace place(List<(String, String)> more) => YfPlace(
      id: 1,
      name: '',
      kind: 'parking',
      names: const [],
      icon: '',
      group: '',
      lon: 0,
      lat: 0,
      known: 0,
      flags: const [],
      area: '',
      street: '',
      house: '',
      postcode: '',
      phone: '',
      website: '',
      hours: '',
      brand: '',
      wikidata: '',
      more: more,
      source: '',
      fromOverture: const [],
    );

    test('the price is always said, also when it is not known', () {
      expect(ParkSpot(place(const []), 0).facts, ['price not known']);
      expect(ParkSpot(place(const [('fee', 'no'), ('capacity', '40')]), 0).facts, ['free', '40 places']);
      expect(ParkSpot(place(const [('fee', 'yes'), ('charge', '20 INR/hour')]), 0).facts, ['20 INR/hour']);
      expect(ParkSpot(place(const [('access', 'private')]), 0).closed, isTrue);
    });

    testWidgets('during guidance the car park becomes the target, and the rest is walked', (tester) async {
      final box = await pumpApp(tester);
      const palika = Spot(at: (77.2189, 28.6305), name: 'Palika Bazaar', kind: 'market', source: 'you');
      final a = await way(tester, box, palika);
      late List<ParkSpot> l;
      await tester.runAsync(() async {
        l = await parkingNear(await box.read(engineProvider.future), palika.at, YfStop());
      });
      expect(l, isNotEmpty);
      expect(l.first.walk, lessThan(900));
      await tester.runAsync(() => box.read(guideProvider.notifier).start(Going(way: a, to: palika)));
      box.read(routerProvider).push('/parking', extra: palika);
      final rows = find.descendant(of: find.byType(ParkingPage), matching: find.byType(YfRow));
      await until(tester, rows);
      await settle(tester);
      await tester.tap(rows.first);
      await untilTrue(tester, () => box.read(guideProvider)?.going.then?.at == palika.at);
      expect(box.read(guideProvider)!.going.to.kind, 'parking');
      await tester.runAsync(() => box.read(guideProvider.notifier).stop());
    });
  });

  group('the parked car', () {
    testWidgets('kept by hand, a floor, a meter that tells in time, and the way back', (tester) async {
      final box = await pumpApp(tester, route: '/parked');
      await tester.tap(find.text('It stands here'));
      await settle(tester);
      expect(box.read(parkedProvider)!.at, delhi);
      await tester.enterText(find.byType(YfField).first, '-2, C 14');
      final before = Clock.unix;
      await tester.tap(find.text('1 h 00'));
      await settle(tester);
      final c = box.read(parkedProvider)!;
      expect(c.floor, '-2, C 14', reason: 'the meter keeps the floor');
      expect(c.until, closeTo(before + 3600, 2));
      expect(Tell.kept!.single.$2, c.until - 600);
      await tester.tap(find.text('No meter'));
      await settle(tester);
      expect(Tell.kept, isEmpty);
      await tester.tap(find.text('Walk there'));
      await settle(tester);
      expect(find.byType(DirectionsPage), findsOneWidget);
      box.read(routerProvider).pop();
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Forget it'));
      await settle(tester);
      expect(box.read(parkedProvider), isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('breaks', () {
    test('two hours count from the last stand of ten minutes', () {
      final x = Wheel();
      expect(x.at(1000, 60), 0);
      expect(x.at(1000 + 7200, 60), 120);
      expect(x.at(8300, 0), 121); // a red light is no rest
      expect(x.at(8400, 60), 123);
      x.at(8500, 0);
      expect(x.at(9100, 0), 0);
      expect(x.at(9200, 50), 0);
      expect(x.at(9200 + 600, 50), 10);
    });

    testWidgets('a nice stop is near the way and ahead of the car', (tester) async {
      final box = await pumpApp(tester);
      final a = await way(
        tester,
        box,
        const Spot(at: (77.2410, 28.5535), name: 'Nehru Place', kind: '', source: 'you'),
      );
      await tester.runAsync(() async {
        final index = (await box.read(engineProvider.future)).index!;
        final x = await findPause(index, a, 0, 30);
        expect(x, isNotNull);
        expect(x!.metres, greaterThan(0));
        expect(x.adds, lessThanOrEqualTo(360));
        expect(x.spot.name, isNotEmpty);
      });
    });
  });

  group('live traffic', () {
    test('the delay is what jams add', () {
      Map<String, Object?> a(Map<String, Object?> s) => {
        'routes': [
          {'summary': s},
        ],
      };
      expect(Traffic.readDelay(a({'travelTimeInSeconds': 900, 'noTrafficTravelTimeInSeconds': 700})), 200);
      expect(Traffic.readDelay(a({'travelTimeInSeconds': 900, 'trafficDelayInSeconds': 60})), 60);
      expect(Traffic.readDelay({'routes': <Object>[]}), isNull);
      expect(Traffic.readDelay(null), isNull);
    });

    testWidgets('asked only with the own key, and never when only offline', (tester) async {
      final net = FakeNet({
        'api.tomtom.com': {
          'routes': [
            {
              'summary': {'travelTimeInSeconds': 800, 'noTrafficTravelTimeInSeconds': 500},
            },
          ],
        },
      });
      final box = await pumpApp(tester, overrides: [net.override]);
      final a = await way(tester, box, khan);
      final t = box.read(trafficProvider), s = box.read(settingsProvider.notifier);
      await tester.runAsync(() async => expect(await t.delay(a), isNull));
      // The places around the end of the way may be loaded: that is not traffic.
      Iterable<FakeAsk> asked() => net.asked.where((x) => x.uri.host == 'api.tomtom.com');
      expect(asked(), isEmpty, reason: '${net.asked.map((x) => x.uri)}');
      s.put(tomtomKey, 'mine');
      await tester.runAsync(() async => expect(await t.delay(a), 300));
      final ask = asked().single;
      expect(ask.uri.queryParameters['traffic'], 'true');
      final sent = jsonDecode(utf8.decode(ask.body.takeBytes())) as Map;
      expect((sent['supportingPoints'] as List).length, greaterThan(5));
      s.put(onlyOffline, true);
      await tester.runAsync(() async => expect(await t.delay(a), isNull));
      expect(asked(), hasLength(1));
    });
  });

  group('sounds and voices', () {
    test('left goes down, right goes up, and the file is a sound', () {
      YfSay s(YfKnock k) => YfSay(kind: YfSayKind.now, text: '', knock: k);
      final l = soundOf(s(YfKnock.left)).where((x) => x.$1 > 0).toList();
      final r = soundOf(s(YfKnock.right)).where((x) => x.$1 > 0).toList();
      expect(l.first.$1, greaterThan(l.last.$1));
      expect(r.first.$1, lessThan(r.last.$1));
      final b = tones(soundOf(s(YfKnock.left)));
      expect(ascii.decode(b.sublist(0, 4)), 'RIFF');
      expect(ByteData.sublistView(b).getUint32(40, Endian.little), b.length - 44);
      expect(ByteData.sublistView(b).getUint32(24, Endian.little), 22050);
    });

    test('each language of the natural voice has all sentences', () {
      expect(talkLanguages.toSet().containsAll(naturalLanguages), isTrue);
      for (final l in talkLanguages) {
        expect(File('assets/talk/$l.json').existsSync(), isTrue, reason: l);
      }
    });

    testWidgets('choosing who speaks, how much and in which language', (tester) async {
      final box = await pumpApp(tester, route: '/guide/voice');
      final s = box.read(settingsProvider.notifier);
      await tester.tap(find.text('Voice of the system'));
      expect(Voice.kept!.single, contains('200'));
      await tester.tap(find.text('Natural voice'));
      await settle(tester);
      expect(find.textContaining('129 MB'), findsOneWidget);
      expect(box.read(voiceProvider).natural, isFalse);
      await tester.tap(find.text('Sounds only'));
      await settle(tester);
      expect(s.get(speakerSetting), 'sounds');
      expect(find.textContaining('129 MB'), findsNothing);
      await see(tester, find.text('Only warnings'));
      await tester.tap(find.text('Only warnings'));
      expect(s.get(levelSetting), 'alerts');
      await see(tester, find.text('Deutsch'));
      await tester.tap(find.text('Deutsch'));
      await settle(tester);
      expect(s.get(voiceLanguage), 'de');
      expect(Voice.kept!.last, 'In 200 Metern links abbiegen.');
      expect(tester.takeException(), isNull);
    });
  });
}
