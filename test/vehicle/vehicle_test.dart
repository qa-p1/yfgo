import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/country.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/garage.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/ui/number_row.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/core/words/money.dart';
import 'package:yfgo/directions/directions.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/vehicle/book.dart';
import 'package:yfgo/vehicle/chargers_page.dart';
import 'package:yfgo/vehicle/fuel.dart';
import 'package:yfgo/world/chargers.dart';

import '../app.dart';

String answer(String n) => File('test/data/answers/$n').readAsStringSync();
Future<void> write(WidgetTester t, String label, String text) async {
  final field = find.descendant(
    of: find.byWidgetPredicate((x) => x is NumberRow && x.label == label),
    matching: find.byType(EditableText),
  );
  await until(t, field); // the page may still be on its way
  await t.enterText(field, text);
}

void main() {
  test('numbers as people write them', () {
    expect(readNumber('1,5'), 1.5);
    expect(readNumber(' 12.25 '), 12.25);
    expect(readNumber('-3'), isNull);
    expect(readNumber('a'), isNull);
    expect(writeNumber(16), '16');
    expect(writeNumber(1.50), '1.5');
    expect(writeNumber(0), '');
  });

  test('the use between full fills', () {
    Fill f(double km, double l, {bool full = true}) => Fill(when: 0, km: km, units: l, money: l * 100, full: full);
    final l = [f(1000, 30), f(1500, 25), f(1700, 10, full: false), f(2000, 15), f(2500, 30)];
    expect(usesOf(l), [5, 5, 6]);
    expect(usesOf([f(0, 30), f(0, 30)]), isEmpty);
  });

  test('lists of prices are read, and what is broken is left out', () {
    final at = readFuel('AT', answer('fuel_at.json'), (16.37, 48.21), 10000);
    expect(at.single.prices, {YfFuel.petrol: 1.459, YfFuel.diesel: 1.499});
    expect(at.single.spot.name, 'Turmöl');
    final de = readFuel(
      'DE',
      jsonEncode({
        'ok': true,
        'stations': [
          {
            'name': 'A',
            'brand': 'ARAL',
            'lat': 52.5,
            'lng': 13.4,
            'diesel': 1.6,
            'e5': false,
            'e10': 1.7,
            'isOpen': true,
            'street': 'Weg',
            'houseNumber': '1',
          },
        ],
      }),
      (13.4, 52.5),
      5000,
    );
    expect(de.single.prices[YfFuel.petrol], 1.7);
    final fr = readFuel(
      'FR',
      jsonEncode({
        'results': [
          {
            'adresse': 'Rue A',
            'ville': 'Paris',
            'geom': {'lon': 2.35, 'lat': 48.85},
            'gazole_prix': 1.61,
            'sp95_prix': null,
            'e10_prix': 1.72,
          },
        ],
      }),
      (2.35, 48.85),
      5000,
    );
    expect(fr.single.prices, {YfFuel.petrol: 1.72, YfFuel.diesel: 1.61});
    final es = readFuel(
      'ES',
      jsonEncode({
        'Fecha': '24/12/2026',
        'ListaEESSPrecio': [
          {
            'Latitud': '40,41',
            'Longitud (WGS84)': '-3,70',
            'Rótulo': 'REPSOL',
            'Dirección': 'Calle',
            'Precio Gasoleo A': '1,45',
            'Precio Gasolina 95 E5': '1,55',
          },
          {'Latitud': '', 'Longitud (WGS84)': '', 'Rótulo': 'X'},
        ],
      }),
      (-3.7, 40.41),
      5000,
    );
    expect(es.single.prices[YfFuel.diesel], 1.45);
    for (final sign in ['|', ';']) {
      final it = readFuel(
        'IT',
        [
          'Estrazione del 2026-12-24',
          'idImpianto;descCarburante;prezzo;isSelf;dtComu',
          '7;Benzina;1.80;0;24/12/2026',
          '7;Benzina;1.70;1;24/12/2026',
          '7;Gasolio;1.60;1;24/12/2026',
        ].join('\n').replaceAll(';', sign),
        (12.5, 41.9),
        5000,
        places: [
          'Estrazione',
          'idImpianto;Gestore;Bandiera;Tipo;Nome;Indirizzo;Comune;Provincia;Latitudine;Longitudine',
          '7;G;Eni;S;N;Via A;Roma;RM;41.9;12.5',
          '8;G;Ip;S;N;Via B;Roma;RM;x;y',
        ].join('\n').replaceAll(';', sign),
      );
      expect(it.single.prices, {YfFuel.petrol: 1.70, YfFuel.diesel: 1.60});
      expect(it.single.spot.name, 'Eni');
    }
  });

  test('chargers of Open Charge Map, and the same one only once', () {
    final l = Chargers.read(jsonDecode(answer('charge_map.json')));
    expect(l, hasLength(2));
    expect(l.first.plugs, ['ccs', 'type2']);
    expect(l.first.kw, 60);
    expect(l.first.perKwh, 18.5);
    expect(l.last.works, isFalse);
    expect(chargerWords(l.first, const Amounts()), 'CCS, Type 2, up to 60 kW, ₹18.50/kWh, Tata Power');
    expect(chargerWords(l.last, const Amounts()), 'Does not work now, plug, power and price not known');
    const own = Charger(
      spot: Spot(at: (77.2271, 28.6001), kind: 'charging'),
    );
    expect(Chargers.joined([own], l, (77.2, 28.6)), hasLength(2));
    expect(own.fits(['ccs']), isTrue, reason: 'not known is not "no"');
    expect(l.first.fits(['chademo']), isFalse);
  });

  testWidgets('a vehicle is added, filled up twice, and its use and price are known', (tester) async {
    Tell.kept = [];
    addTearDown(() => Tell.kept = null);
    final box = await pumpApp(tester, route: '/garage');
    await tester.tap(find.text('Add a vehicle'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText).first, 'Hatchback');
    await write(tester, 'Tank', '40');
    await tester.tap(find.text('Keep it'));
    await settle(tester);
    expect(find.text('Hatchback'), findsWidgets);
    final v = box.read(garageProvider).single;
    expect(v.holds, 40);
    expect(box.read(settingsProvider.notifier).get(carSetting), v.id);
    for (final (km, l, money) in [('1000', '30', '3000'), ('1500', '30', '3000')]) {
      await tester.tap(find.text('I just filled up'));
      await settle(tester);
      await write(tester, 'Filled', l);
      await write(tester, 'Paid', money);
      await write(tester, 'On the clock', km);
      await tester.pump();
      await tester.tap(find.text('Keep it').last);
      await settle(tester, rounds: 24);
    }
    expect(box.read(garageProvider).single.per100, closeTo(6, 0.01));
    expect(box.read(pricesProvider(YfFuel.petrol)).fuel, 100);
    await see(tester, find.text('Fuel book'));
    expect(find.textContaining('6.0 l for 100 km'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the size of a truck: what is not known is said', (tester) async {
    final box = await pumpApp(tester);
    await tester.runAsync(
      () => box
          .read(dbProvider)
          .put(
            Table.vehicles,
            const MyVehicle(name: 'Lorry', kind: YfVehicleKind.truck, height: 4, weight: 12).toJson(),
            id: 'lorry',
          ),
    );
    box.read(routerProvider).push('/garage');
    await until(tester, find.text('4.0 m high, 12.0 t'));
    await until(tester, find.textContaining('Low bridges'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('an electric car: its edge on the map, the charge at the end, chargers', (tester) async {
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    await tester.runAsync(
      () => box
          .read(dbProvider)
          .put(
            Table.vehicles,
            const MyVehicle(name: 'Nexon', fuel: YfFuel.electric, holds: 40, left: 0.02, plugs: ['ccs']).toJson(),
            id: 'nexon',
          ),
    );
    box.read(routerProvider).push('/garage/range', extra: 'nexon');
    await until(tester, find.textContaining('About '));
    for (var i = 0; i < 40 && box.read(mapProvider).drawn['area'] == null; i++) {
      await settle(tester, rounds: 3);
    }
    expect(box.read(mapProvider).drawn['area'], isNotNull, reason: wordsOf(tester));
    box.read(routerProvider).pop();
    await settle(tester);
    expect(box.read(mapProvider).drawn['area'], isNull);
    box
        .read(routerProvider)
        .push(
          '/directions',
          extra: const DirectionsAsk(
            to: Spot(at: (77.2295, 28.6129), name: 'India Gate'),
          ),
        );
    await until(tester, find.textContaining('Fastest', findRichText: true));
    await see(tester, find.text('Plan stops to charge'));
    await tester.tap(find.text('Plan stops to charge'));
    await settle(tester, rounds: 40);
    expect(find.text('Looking for the best stops'), findsNothing, reason: wordsOf(tester));
    expect(tester.takeException(), isNull);
    box.read(routerProvider).push('/chargers');
    await settle(tester, rounds: 20);
    await see(tester, find.text('Know more chargers'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every page holds on the smallest phone with the largest words', (tester) async {
    final box = await pumpApp(tester, size: const Size(320, 568), words: 1.6);
    await tester.runAsync(
      () => box
          .read(dbProvider)
          .put(
            Table.vehicles,
            const MyVehicle(
              name: 'My very long name of a car',
              fuel: YfFuel.electric,
              height: 1.5,
              width: 1.7,
            ).toJson(),
            id: 'a',
          ),
    );
    for (final (page, extra) in [
      ('/garage', null),
      ('/garage/edit', 'a'),
      ('/garage/fill', 'a'),
      ('/garage/range', 'a'),
      ('/garage/prices', null),
      ('/chargers', null),
      ('/fuel', null),
      ('/keys', null),
    ]) {
      box.read(routerProvider).push(page, extra: extra);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: page);
      expect(find.byType(YfIconButton), findsWidgets, reason: page);
      box.read(routerProvider).pop();
      await settle(tester, rounds: 4);
    }
  });

  testWidgets('the country is known without the net', (tester) async {
    final box = await pumpApp(tester);
    expect(box.read(settingsProvider.notifier).get(countrySetting), 'IN');
    expect(watchCountry, isNotNull);
    expect(Clock.unix, greaterThan(0));
  });
}
