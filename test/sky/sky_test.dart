import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/sky/keyed.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/map/layers/layer.dart';
import 'package:yfgo/core/keys.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/weather.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/sky/planes_page.dart';
import 'package:yfgo/sky/sunset_page.dart';
import 'package:yfgo/sky/tonight_page.dart';
import 'package:yfgo/sky/warnings.dart';

import '../app.dart';
import '../net.dart';

Map<String, Object> _met(int from) => {
  'properties': {
    'timeseries': [
      for (var h = 0; h < 60; h++)
        {
          'time': DateTime.fromMillisecondsSinceEpoch((from + h * 3600) * 1000, isUtc: true).toIso8601String(),
          'data': {
            'instant': {
              'details': {
                'air_temperature': 20 + h % 10,
                'wind_speed': 3.0,
                'wind_from_direction': 90,
                'cloud_area_fraction': 10,
              },
            },
            'next_1_hours': {
              'summary': {'symbol_code': h >= 5 && h < 8 ? 'rain' : 'clearsky_day'},
              'details': {'precipitation_amount': h >= 5 && h < 8 ? 2.0 : 0.0},
            },
          },
        },
      for (var k = 0; k < 28; k++)
        {
          'time': DateTime.fromMillisecondsSinceEpoch(
            (from + (60 + k * 6) * 3600) * 1000,
            isUtc: true,
          ).toIso8601String(),
          'data': {
            'instant': {
              'details': {
                'air_temperature': 18 + k % 4 * 2,
                'wind_speed': 2.0,
                'wind_from_direction': 180,
                'cloud_area_fraction': 80,
              },
            },
            'next_6_hours': {
              'summary': {'symbol_code': 'cloudy'},
              'details': {'precipitation_amount': 0.6},
            },
          },
        },
    ],
  },
};

Map<String, Object> _quake(String id, double mag, double lon, double lat, int when) => {
  'type': 'Feature',
  'id': id,
  'geometry': {
    'type': 'Point',
    'coordinates': [lon, lat, 10],
  },
  'properties': {'mag': mag, 'place': 'near $id', 'time': when * 1000, 'url': 'https://earthquake.usgs.gov/$id'},
};

void main() {
  final now = Clock.unix ~/ 3600 * 3600;

  test('the words of MET Norway become ten days with rain in them', () {
    final f = readMetNo(_met(now), now), days = f.days(0);
    expect(days.length, greaterThanOrEqualTo(8));
    expect(f.now!.code, 0);
    expect(f.turnOfRain(), (now + 5 * 3600, true));
    expect(days.first.high, greaterThan(days.first.low!));
    expect(codeOfSymbol('lightrainshowers_day'), 51);
    expect(codeOfSymbol('heavysnow'), 73);
    expect(codeOfSymbol('rainandthunder'), 95);
    expect(codeOfSymbol(''), isNull);
  });

  test('a first weather service that says "too many asked" costs no time, and the air is there all the same', () async {
    final d = await Directory.systemTemp.createTemp();
    addTearDown(() => d.deleteSync(recursive: true));
    final net = FakeNet({
      'api.open-meteo.com': 429,
      'api.met.no': _met(now),
      'air-quality-api.open-meteo.com': {
        'hourly': {
          'time': [now, now + 3600],
          'european_aqi': [71, 80],
        },
      },
    });
    final c = net.client(d), since = Stopwatch()..start();
    for (var i = 0; i < 2; i++) {
      final f = await askWeather(c, (77.2 + i, 28.6));
      expect((f.from, f.now!.air), ('MET Norway', 71));
    }
    expect(since.elapsed, lessThan(const Duration(seconds: 4)));
    // The service refuses more than seven days of air.
    final air = net.asked.firstWhere((a) => a.uri.host.startsWith('air')).uri;
    expect(int.parse(air.queryParameters['forecast_days']!), lessThanOrEqualTo(7));
  });

  test('warnings: a strong quake is near for more people, and a small one for nobody', () {
    final l = readQuakes({
      'features': [_quake('a', 6.5, 78, 29, now), _quake('b', 3, 77.3, 28.6, now), _quake('c', 5, 100, 0, now)],
    });
    expect(l.map((x) => x.level), [2, 0, 1]);
    expect(nearOf(l, delhi).map((x) => x.id), ['qa']);
    final g = readGdacs({
      'features': [
        {
          'geometry': {
            'type': 'Point',
            'coordinates': [80, 13],
          },
          'properties': {
            'eventtype': 'TC',
            'eventid': 1,
            'name': 'Storm X',
            'alertlevel': 'Orange',
            'iscurrent': 'true',
            'datemodified': '2026-12-25T10:00:00',
            'url': {'report': 'https://www.gdacs.org/x'},
            'severitydata': {'severitytext': 'Winds of 100 km/h'},
          },
        },
        {'geometry': null, 'properties': {}},
      ],
    });
    expect(g.single.kind, WarnKind.storm);
    expect(g.single.level, 1);
    expect(readGdacs('nonsense'), isEmpty);
    expect(readQuakes(const {'features': 7}), isEmpty);
  });

  test('planes: both services are read, the ones on the ground are left out, and they fly on', () {
    for (final key in ['ac', 'aircraft']) {
      final l = readPlanes({
        key: [
          {'hex': '8', 'flight': 'AIC1 ', 'lon': 77.0, 'lat': 28.0, 'alt_baro': 10000, 'gs': 400.0, 'track': 90.0},
          {'hex': '9', 'lon': 77.0, 'lat': 28.0, 'alt_baro': 'ground'},
          {'hex': '10'},
        ],
      });
      expect(l.single.title, 'AIC1');
      expect(l.single.high, closeTo(3048, 1));
      expect(planeAfter(l.single, 10).$1, greaterThan(77.02));
    }
  });

  test('a free sight and a real viewpoint win the sunset', () {
    double s(double covered, double metres, String kind) =>
        sunsetScore(covered: covered, metres: metres, known: 0, kind: kind);
    expect(s(0, 3000, 'viewpoint'), greaterThan(s(6, 3000, 'viewpoint')));
    expect(s(0, 3000, 'viewpoint'), greaterThan(s(0, 3000, 'park')));
    expect(s(0, 2000, 'peak'), greaterThan(s(0, 24000, 'peak')));
  });

  test('northern lights are found from some way south of them', () {
    final a = readAurora({
      'coordinates': [
        [20, 68, 60],
        [340, 70, 30],
        [0, 0, 1],
      ],
    });
    expect(auroraAt(a, (19, 66)), 60);
    expect(auroraAt(a, (-20, 70)), 30);
    expect(auroraAt(a, delhi), 0);
  });

  FakeNet net() => FakeNet({
    'api.met.no': _met(now),
    'earthquake.usgs.gov': {
      'features': [_quake('a', 6.5, 78, 29, now), _quake('c', 5, 100, 0, now)],
    },
    'www.gdacs.org': {'features': <Object>[]},
    'opendata.adsb.fi': {
      'aircraft': [
        {
          'hex': '8',
          'flight': 'AIC1 ',
          'lon': 77.2,
          'lat': 28.62,
          'alt_baro': 10000,
          'gs': 400.0,
          'track': 90.0,
          'desc': 'BOEING 777',
        },
      ],
    },
  });

  testWidgets('sky-2: ten days of weather anywhere, and a badge on the start page that opens it', (t) async {
    await pumpApp(t, route: '/weather', size: const Size(390, 1800), overrides: [net().override]);
    await until(t, find.text('Today'));
    expect(find.textContaining('Rain from'), findsOneWidget);
    expect(find.textContaining('MET Norway'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('sky-8: a word when a quake is near, and a list with the near ones first', (t) async {
    await pumpApp(t, route: '/warnings', size: const Size(390, 1800), overrides: [net().override]);
    await until(t, find.text('One is near you.'));
    expect(t.getTopLeft(find.textContaining('near a')).dy, lessThan(t.getTopLeft(find.textContaining('near c')).dy));
  });

  testWidgets('sky-9: when the first service is busy the second one is asked, and a tap names the plane', (t) async {
    final n = net(), box = await pumpApp(t, route: '/planes', size: const Size(390, 1600), overrides: [n.override]);
    await until(t, find.textContaining('One plane'));
    expect(n.asked.map((a) => a.uri.host), containsAllInOrder(['api.adsb.lol', 'opendata.adsb.fi']));
    // Never the exact place of the person.
    expect(n.asked.firstWhere((a) => a.uri.host == 'opendata.adsb.fi').uri.path, contains('/lat/28.6/lon/77.2/'));
    final hands = box.read(mapProvider);
    hands.cam.value ??= const Cam(delhi, 9);
    hands.onTap!(const MapTap((77.2, 28.62), Offset.zero));
    await settle(t);
    expect(find.text('From where to where?'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('every page of the sky opens on the smallest phone with large words, without internet too', (t) async {
    for (final dead in [false, true]) {
      for (final r in ['/weather', '/warnings', '/planes', '/tonight', '/sunset', '/cool']) {
        final n = net()..dead = dead;
        await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [n.override]);
        await settle(t);
        expect(t.takeException(), isNull, reason: '$r dead: $dead');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }
    }
  });

  test('what a station measures is read with who measures it, and nonsense is nothing', () {
    final s = AirStation.read({
      'status': 'ok',
      'data': {
        'aqi': 154,
        'attributions': [
          {'name': 'Central Board'},
          {'name': 'WAQI'},
          7,
        ],
        'city': {
          'geo': [28.6, 77.2],
          'name': 'Mandir Marg',
          'url': 'https://aqicn.org/city/delhi',
        },
      },
    })!;
    expect((s.index, s.name, s.at), (154, 'Mandir Marg', (77.2, 28.6)));
    expect(s.by, ['Central Board', 'WAQI']);
    for (final x in [
      null,
      7,
      {'status': 'error', 'data': 'Invalid key'},
      {
        'status': 'ok',
        'data': {'aqi': '-', 'city': <String, Object>{}},
      },
    ]) {
      expect(AirStation.read(x), isNull);
    }
  });

  test('cameras are read, and those that are off or have no picture are left out', () {
    Map<String, Object?> cam(String title, {String status = 'active', Object? images}) => {
      'title': title,
      'webcamId': 7,
      'status': status,
      'lastUpdatedOn': '2026-12-25T10:00:00.000Z',
      'images':
          images ??
          {
            'current': {'preview': 'https://images-webcams.windy.com/7.jpg'},
          },
      'location': {'latitude': 32.2, 'longitude': 77.1, 'city': 'Manali'},
    };
    final l = SkyCamera.read({
      'webcams': [cam('Mall Road'), cam('Off', status: 'inactive'), cam('No picture', images: <String, Object>{}), 3],
    });
    expect(l.single.title, 'Mall Road');
    expect(l.single.page, contains('/webcams/7'));
    expect(l.single.when, 1798192800);
    expect(SkyCamera.read(null), isEmpty);
  });

  testWidgets('layers with a key are there as soon as the key is, and go with it', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    bool has(String id) => MapLayers.all.value.any((l) => l.id == id);
    final s = box.read(settingsProvider.notifier);
    expect(has('owm-rain') || has('stations'), isFalse);
    s
      ..put(openWeatherKey, 'a')
      ..put(stationsKey, 'b');
    await settle(t);
    expect(has('owm-rain') && has('owm-clouds') && has('stations'), isTrue);
    s.forget(openWeatherKey);
    await settle(t);
    expect(has('owm-rain'), isFalse);
    expect(has('stations'), isTrue);
    s.forget(stationsKey);
    await settle(t);
    // Without a key the page of cameras leads to the keys.
    box.read(routerProvider).push('/cameras');
    await until(t, find.text('This needs a free key of Windy.'));
    await t.tap(find.text('Add a key'));
    await until(t, find.text('Mapillary'));
  });
}
