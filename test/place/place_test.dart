import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/hours.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/weather.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/core/parked.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/ui/qr.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/place/best_time.dart';
import 'package:yfgo/place/facts.dart';
import 'package:yfgo/place/place_page.dart';
import 'package:yfgo/place/mine.dart';
import 'package:yfgo/place/reviews.dart';
import 'package:yfgo/place/share_page.dart';
import 'package:yfgo/place/street.dart';
import 'package:yfgo/place/wiki.dart';
import 'package:yfgo/router.dart';

import '../app.dart';
import '../net.dart';

/// A place with everything, as the world files give it.
YfPlace full({String hours = 'Mo-Su 10:00-17:30; PH off', String kind = 'sight', List<(String, String)>? more}) =>
    YfPlace(
      id: (1 << 44) | 4711,
      name: 'India Gate',
      names: const [('hi', 'इंडिया गेट'), ('fr', "Porte de l'Inde")],
      kind: kind,
      icon: 'camera',
      group: 'sight',
      lon: 77.2295,
      lat: 28.6129,
      known: 0.9,
      flags: const ['wheelchair', 'free', 'card', 'outdoor'],
      area: 'New Delhi',
      street: 'Kartavya Path',
      house: '1',
      postcode: '110001',
      phone: '+91 11 2336 5358',
      website: 'https://www.delhitourism.gov.in/',
      hours: hours,
      brand: '',
      wikidata: 'Q206568',
      more:
          more ??
          const [
            ('height', '42'),
            ('architect', 'Edwin Lutyens'),
            ('start_date', '1931'),
            ('cuisine', 'indian;coffee_shop'),
          ],
      source: 'openstreetmap',
      fromOverture: const ['phone'],
    );

final answers = <String, Object>{
  'www.wikidata.org': {
    'entities': {
      'Q206568': {
        'sitelinks': {
          'enwiki': {'site': 'enwiki', 'title': 'India Gate'},
        },
        'claims': {
          'P18': [
            {
              'mainsnak': {
                'datavalue': {'value': 'India Gate.jpg', 'type': 'string'},
              },
            },
          ],
        },
      },
    },
  },
  'en.wikipedia.org/api/rest_v1/page/summary/India_Gate': {
    'type': 'standard',
    'title': 'India Gate',
    'extract': 'India Gate is a war memorial. It stands in New Delhi. A third sentence follows.',
    'content_urls': {
      'mobile': {'page': 'https://en.m.wikipedia.org/wiki/India_Gate'},
    },
  },
  'en.wikipedia.org/w/api.php': {
    'query': {
      'pages': [
        {'title': 'India Gate', 'extract': 'India Gate is a war memorial.\n\n== History ==\nIt was opened in 1931.'},
      ],
    },
  },
  'commons.wikimedia.org': {
    'query': {
      'pages': [
        {
          'title': 'File:India Gate.jpg',
          'imageinfo': [
            {
              'mime': 'image/jpeg',
              'thumburl': 'https://upload.wikimedia.org/thumb/640px-India_Gate.jpg',
              'descriptionurl': 'https://commons.wikimedia.org/wiki/File:India_Gate.jpg',
              'extmetadata': {
                'Artist': {'value': '<a href="x">Asha &amp; Co</a>'},
                'LicenseShortName': {'value': 'CC BY-SA 4.0'},
              },
            },
          ],
        },
        {
          'title': 'File:No licence.jpg',
          'imageinfo': [
            {
              'mime': 'image/jpeg',
              'thumburl': 'https://upload.wikimedia.org/thumb/640px-No.jpg',
              'extmetadata': <String, Object>{},
            },
          ],
        },
      ],
    },
  },
  'api.mangrove.reviews/reviews': {
    'reviews': [
      {
        'signature': 'abc',
        'kid': 'x',
        'payload': {
          'rating': 80,
          'opinion': 'Come at sunset.',
          'iat': 1760000000,
          'sub': 'geo:',
          'metadata': {'nickname': 'Kabir'},
        },
      },
      {
        'signature': 'def',
        'payload': {'rating': 100, 'iat': 1750000000, 'sub': 'geo:'},
      },
    ],
  },
};

void main() {
  // How an address is written is known by the core.
  setUpAll(() => Core.open(library: coreLibrary));

  tearDown(() => Clock.now = DateTime.now);

  testWidgets('place-1, 2, 4, 6, 7, 14, private-4: the card has everything with its source', (t) async {
    // 15:00 in Delhi on a Tuesday.
    Clock.now = () => DateTime.fromMillisecondsSinceEpoch(1765272600 * 1000);
    final net = FakeNet(answers);
    final box = await pumpApp(
      t,
      size: const Size(390, 5600),
      overrides: [net.override],
      route: '/place',
      extra: Spot.of(full()),
    );
    await until(t, find.text('4.5'));
    await until(t, find.textContaining('war memorial'));
    expect(find.text('India Gate'), findsOneWidget);
    expect(find.text('इंडिया गेट'), findsOneWidget);
    expect(find.textContaining('until 17:30', findRichText: true), findsWidgets);
    expect(find.text('India Gate is a war memorial. It stands in New Delhi.'), findsOneWidget);
    expect(find.text('+91 11 2336 5358'), findsOneWidget);
    expect(find.text('Built 1931 by Edwin Lutyens'), findsOneWidget);
    expect(find.text('42 m high'), findsOneWidget);
    expect(find.text('Step free'), findsOneWidget);
    expect(find.text('Come at sunset.'), findsOneWidget);
    expect(find.text('4.5'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('Website'), findsOneWidget);
    expect(find.text('Best time to go'), findsOneWidget);
    expect(((box.read(mapProvider).drawn['pins']! as Map)['features'] as List).length, greaterThanOrEqualTo(1));
    await t.tap(find.text('+91 11 2336 5358'));
    await settle(t);
    expect(find.text('Open lists of places'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('what is changed at the same moment all stays, in one row', (t) async {
    final net = FakeNet(answers), spot = Spot.of(full());
    final box = await pumpApp(t, size: const Size(390, 5600), overrides: [net.override], route: '/place', extra: spot);
    final yours = box.read(yourPlaces);
    await t.runAsync(
      () => Future.wait([
        yours.set(spot, {'saved': true}),
        yours.set(spot, {'note': 'Best table at the window'}),
        yours.set(spot, {'been': true}),
        yours.set(spot, {'rating': 4}),
      ]),
    );
    await untilTrue(t, () => box.read(yourPlacesProvider).isNotEmpty);
    await settle(t);
    final y = box.read(yourPlacesProvider).single;
    expect((y.saved, y.note, y.been, y.rating), (true, 'Best table at the window', true, 4));
  });

  testWidgets('a note stays in its field while it is written down', (t) async {
    final net = FakeNet(answers), spot = Spot.of(full());
    final box = await pumpApp(t, size: const Size(390, 5600), overrides: [net.override], route: '/place', extra: spot);
    await t.enterText(find.byType(TextField), 'Gate code 4711');
    // The timer has run and the row is not there yet. Whatever builds the page now must not bring the old words back.
    await t.pump(const Duration(milliseconds: 750));
    expect(box.read(yourPlacesProvider), isEmpty);
    t.element(find.byType(MineCard)).markNeedsBuild();
    await t.pump();
    expect(find.text('Gate code 4711'), findsOneWidget);
    await untilTrue(t, () => box.read(yourPlacesProvider).isNotEmpty);
    expect(box.read(yourPlacesProvider).single.note, 'Gate code 4711');
  });

  testWidgets('saved with one tap, noted, named, and found again', (t) async {
    final net = FakeNet(answers), spot = Spot.of(full());
    final box = await pumpApp(t, size: const Size(390, 5600), overrides: [net.override], route: '/place', extra: spot);
    await t.tap(find.bySemanticsLabel('Save').first);
    await until(t, find.text('Saved'));
    expect(box.read(yourPlacesProvider).single.saved, isTrue);
    await t.enterText(find.byType(TextField), 'Gate code 4711');
    await t.pump(const Duration(seconds: 1));
    await untilTrue(t, () => box.read(yourPlacesProvider).single.note == 'Gate code 4711');
    expect(box.read(yourPlacesProvider).single.saved, isTrue);
    await t.tap(find.text('You were here'));
    await untilTrue(t, () => box.read(yourPlacesProvider).single.been);
  });

  testWidgets('smart-9: it says that you come too late', (t) async {
    // 17:22 in Delhi.
    Clock.now = () => DateTime.fromMillisecondsSinceEpoch(1765281120 * 1000);
    await pumpApp(
      t,
      size: const Size(390, 2600),
      overrides: [FakeNet().override],
      route: '/place',
      extra: Spot.of(full()),
    );
    await settle(t, rounds: 20);
    expect(find.textContaining('Closes at 17:30'), findsOneWidget);
  });

  testWidgets('a long press drops a pin with address and codes', (t) async {
    final box = await pumpApp(t, size: const Size(390, 2600), overrides: [FakeNet().override]);
    box.read(mapProvider).tapped(const MapTap((77.2185, 28.6288), Offset(100, 100), long: true));
    await settle(t, rounds: 20);
    expect(find.textContaining('39J'), findsWidgets);
    expect(find.text('DIGIPIN'), findsOneWidget);
    expect(find.text('Plus code'), findsOneWidget);
    expect(find.text('Right here'), findsOneWidget);
    // A tap on a sign opens its place.
    box
        .read(mapProvider)
        .tapped(
          const MapTap(
            (77.2190, 28.6330),
            Offset(10, 10),
            what: [
              MapThing('places-of-interest', {'name': "Wenger's", 'kind': 'bakery'}, (77.2190, 28.6330)),
            ],
          ),
        );
    await settle(t, rounds: 20);
    expect(find.text("Wenger's"), findsWidgets);
    expect(box.read(routerProvider).state.uri.path, '/place');
  });

  testWidgets('your own dot answers a tap and a hold, over everything else that is there', (t) async {
    final box = await pumpApp(t, size: const Size(390, 2600), overrides: [FakeNet().override]);
    final hands = box.read(mapProvider)..cam.value = const Cam(delhi, 16);
    for (final long in [true, false]) {
      hands.tapped(
        MapTap(
          (delhi.$1 + 0.0001, delhi.$2),
          const Offset(10, 10),
          long: long,
          what: [
            MapThing('places-of-interest', {'name': 'Cafe', 'kind': 'cafe'}, delhi),
          ],
        ),
      );
      await settle(t, rounds: 20);
      expect(box.read(routerProvider).state.uri.path, '/here');
      expect(find.text('You are here'), findsOneWidget);
      expect(find.text('DIGIPIN'), findsOneWidget);
      if (long) {
        box.read(routerProvider).pop();
        await settle(t);
      }
    }
    await t.tap(find.text('I live here'));
    await untilTrue(t, () => box.read(yourPlacesProvider).any((y) => y.role == 'home'));
    await t.tap(find.text('I parked here'));
    await settle(t, rounds: 20);
    expect(box.read(parkedProvider)!.at, delhi);
    expect(box.read(routerProvider).state.uri.path, '/parked');
    // Far from the dot it is a pin as before.
    hands.tapped(const MapTap((77.2185, 28.6288), Offset(100, 100), long: true));
    await settle(t, rounds: 20);
    expect(box.read(routerProvider).state.uri.path, '/place');
  });

  testWidgets('your speed is on the map while you ride, and only then', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    Future<void> go(double speed, int i) async {
      box
          .read(meProvider.notifier)
          .hear(
            Here((delhi.$1 + i * 0.0002, delhi.$2), when: Clock.unix + i.toDouble(), off: 6, speed: speed, heading: 90),
          );
      await settle(t, rounds: 3);
    }

    await go(1.3, 1);
    expect(find.text('km/h'), findsNothing, reason: 'on foot');
    await go(10, 2);
    await go(12.5, 3);
    expect(find.text('45'), findsOneWidget);
    expect(find.text('km/h'), findsOneWidget);
    await go(0, 4);
    await t.pump(const Duration(seconds: 31));
    await settle(t, rounds: 3);
    expect(find.text('km/h'), findsNothing);
  });

  testWidgets('offline everything opens and says what it lacks', (t) async {
    final net = FakeNet()..offline = true;
    await pumpApp(t, size: const Size(390, 5600), overrides: [net.override], route: '/place', extra: Spot.of(full()));
    await until(t, find.textContaining('Only offline'));
    expect(net.asked, isEmpty);
    expect(t.takeException(), isNull);
  });

  for (final s in const [Size(320, 568), Size(844, 390), Size(1280, 820)]) {
    testWidgets('the page fits at $s with large words', (t) async {
      await pumpApp(
        t,
        size: s,
        words: 1.6,
        overrides: [FakeNet(answers).override],
        route: '/place',
        extra: Spot.of(full()),
      );
      await settle(t, rounds: 20);
      expect(t.takeException(), isNull);
      await t.drag(find.text('India Gate').first, const Offset(0, -500));
      await settle(t);
      await t.drag(find.byType(ListView).last, const Offset(0, -1500));
      await settle(t);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('place-13: links, words and a code', (t) async {
    await pumpApp(
      t,
      size: const Size(390, 1400),
      overrides: [FakeNet().override],
      route: '/place/share',
      extra: Spot.of(full()),
    );
    expect(find.textContaining('openstreetmap.org/?mlat=28.612900&mlon=77.229500'), findsWidgets);
    expect(find.byType(QrCard), findsOneWidget);
    expect(find.text('Share India Gate'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('ShareForms', () {
    const s = Spot(at: (77.2295, 28.6129), name: 'India Gate');
    expect(ShareForms.geo(s), 'geo:28.612900,77.229500?q=28.612900,77.229500(India%20Gate)');
  });

  test('links are whole addresses, whatever was written', () {
    final l = linksOf(const {
      'contact:instagram': '@sharma.tea',
      'contact:facebook': 'https://www.facebook.com/sharma',
      'email': 'chai@example.org;two@example.org',
      'contact:whatsapp': '+91 98100 00000',
    });
    expect(l.instagram, 'https://www.instagram.com/sharma.tea');
    expect(l.facebook, 'https://www.facebook.com/sharma');
    expect(l.mail, 'chai@example.org');
    expect(l.whatsapp, 'https://wa.me/919810000000');
    final no = linksOf(const {'contact:instagram': 'our page; ask us', 'email': 'none', 'whatsapp': 'yes'});
    expect('${no.instagram}${no.mail}${no.whatsapp}', isEmpty);
  });

  testWidgets('what travellers wrote stands on the card, with its page and licence', (t) async {
    final s = Spot.of(
      full(
        more: const [
          ('voyage', 'A Mughal fort. Go early.'),
          ('voyage:price', '35 INR'),
          ('voyage:page', 'Delhi/North'),
          ('socket:type2', '2'),
          ('charging_station:output', '22 kW'),
        ],
      ),
    );
    await pumpApp(t, route: '/place', extra: s, size: const Size(390, 5000), overrides: [FakeNet().override]);
    await settle(t);
    expect(find.text('A Mughal fort. Go early.'), findsOneWidget);
    expect(find.text('35 INR'), findsOneWidget);
    expect(find.textContaining('Delhi/North (CC BY-SA 4.0)'), findsOneWidget);
    expect(find.text('Type 2 × 2'), findsOneWidget);
    expect(find.text('22 kW'), findsOneWidget);
  });

  test('photos without a licence are left out, names have no tags', () {
    final l = Wiki.readPhotos(jsonDecode(jsonEncode(answers['commons.wikimedia.org'])));
    expect(l.single.author, 'Asha & Co');
    expect(l.single.large, contains('1280px-'));
    expect(Wiki.readPhotos('broken'), isEmpty);
    expect(Wiki.readSummary({'type': 'disambiguation', 'extract': 'x'}, 'en', 0), isNull);
  });

  test('place-5: Panoramax answers, and the next photo ahead', () {
    Map<String, Object?> f(String id, double lon, double lat, double az) => {
      'id': id,
      'geometry': {
        'type': 'Point',
        'coordinates': [lon, lat],
      },
      'properties': {
        'datetime': '2024-05-01T10:00:00Z',
        'license': 'CC-BY-SA-4.0',
        'view:azimuth': az,
        'pers:interior_orientation': {'field_of_view': 360},
      },
      'providers': [
        {'name': 'Asha'},
      ],
      'assets': {
        'thumb': {'href': 'https://x/t.jpg'},
        'sd': {'href': 'https://x/s.jpg'},
      },
    };
    final l = StreetPhotos.readPanoramax({
      'features': [
        f('a', 2.35, 48.85, 90),
        f('b', 2.35015, 48.85, 90),
        f('c', 2.3499, 48.85, 90),
        {'id': 'broken'},
      ],
    });
    expect(l.length, 3);
    expect(l.first.by, 'Asha');
    expect(l.first.round, isTrue);
    expect(nextPhoto(l.first, 90, l)?.id, 'b');
    expect(nextPhoto(l.first, 270, l)?.id, 'c');
    expect(nextPhoto(l.first, 0, l), isNull);
  });

  testWidgets('place-6: a review is signed so that others can check it', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await t.runAsync(() async {
      final jwt = await Mangrove.token({'sub': 'geo:1,2', 'rating': 80});
      final p = jwt.split('.');
      expect(p.length, 3);
      Object? read(String s) => jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(s))));
      expect((read(p[0])! as Map)['alg'], 'ES256');
      expect((read(p[1])! as Map)['rating'], 80);
      expect(base64Url.decode(base64Url.normalize(p[2])).length, 64);
      // openssl reads the public half as a key of the right kind.
      final pem = (read(p[0])! as Map)['kid']! as String;
      final der = base64.decode(pem.replaceAll(RegExp('-----[A-Z ]+-----'), ''));
      final f = File('${Directory.systemTemp.path}/yfgo-key.der')..writeAsBytesSync(der);
      final r = await Process.run('openssl', ['ec', '-pubin', '-inform', 'DER', '-in', f.path, '-text', '-noout']);
      if (r.exitCode != 127) expect('${r.stdout}', contains('prime256v1'));
    });
  });

  testWidgets('place-12: the best time is open, mild, and in the light', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    // 9:30 in Delhi in June.
    const now = 1749528000;
    final hours = OpenHours.of('Mo-Su 06:00-19:30', 77.2295, 28.6129);
    final hot = Forecast([
      for (var i = 0; i < 40; i++)
        WeatherHour(when: now ~/ 3600 * 3600 + i * 3600, feels: 37 + 7 * math.cos((i - 5) * math.pi / 12), rain: 0),
    ]);
    final b = bestTime((77.2295, 28.6129), now: now, hours: hours, weather: hot);
    final hour = ((b.from! + 19800) ~/ 3600) % 24;
    expect(hour, anyOf(inInclusiveRange(6, 8), inInclusiveRange(17, 18)));
    expect(b.why, contains('open'));
    expect(b.hours.where((h) => h.good == 0), isNotEmpty);
    // Never open: no time is made up.
    final shut = bestTime((77.2295, 28.6129), now: now, hours: OpenHours.of('off', 77.2295, 28.6129));
    expect(shut.from, isNull);
  });

  testWidgets('private-6: what is not known is said', (t) async {
    await pumpApp(
      t,
      size: const Size(390, 2600),
      overrides: [FakeNet().override],
      route: '/place',
      extra: const Spot(at: (77.2190, 28.6330), name: 'Some cafe', kind: 'cafe', id: 12),
    );
    await settle(t, rounds: 20);
    expect(find.text('Step free: not known'), findsOneWidget);
    final f = factsOf(Spot.of(full(hours: '')), null, const Amounts());
    expect(f.any((x) => x.title.contains('Rating')), isFalse);
  });
}
