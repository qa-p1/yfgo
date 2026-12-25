import 'dart:io';

import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/directions/avoid_page.dart';
import 'package:yfgo/directions/directions.dart';
import 'package:yfgo/directions/directions_page.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/files.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';

const gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight', source: 'you');
const market = Spot(at: (77.2300, 28.6305), name: 'Bengali Market', kind: 'market', source: 'you');
const lane = Spot(at: (77.2140, 28.6215), name: 'Church', kind: 'sight', source: 'you');

void main() {
  testWidgets('directions: times of all kinds, three ways, another one, a wish', (tester) async {
    final box = await pumpApp(
      tester,
      route: '/directions',
      extra: const DirectionsAsk(to: gate),
    );
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    await until(tester, find.textContaining('Fastest', findRichText: true));
    expect(find.text('Where I am'), findsOneWidget);
    expect(find.text('India Gate'), findsWidgets);
    expect(find.text('Start'), findsOneWidget);
    expect(box.read(mapProvider).drawn['route'], isNotNull);
    expect(box.read(mapProvider).drawn['alts'], isNotNull);

    await tester.tap(find.bySemanticsLabel(RegExp('^Walk')).first);
    await settle(tester);
    expect(find.textContaining('kcal'), findsWidgets);
    await see(tester, find.text('Shade'));
    await tester.tap(find.text('Shade'));
    await settle(tester);
    await see(tester, find.text('Side by side'));
    expect(tester.takeException(), isNull);

    await tester.tap(find.bySemanticsLabel('Back').first);
    await settle(tester);
    expect(find.text('Where to?'), findsOneWidget);
    expect(box.read(mapProvider).drawn['route'], isNull, reason: 'what a page draws it takes away');
  });

  testWidgets('directions: nothing breaks when they are small, wide, or far away', (tester) async {
    await pumpApp(
      tester,
      size: const Size(320, 568),
      words: 1.6,
      route: '/directions',
      extra: const DirectionsAsk(to: gate),
    );
    await until(tester, find.text('Start'));
    await tester.drag(find.text('Directions'), const Offset(0, -500));
    await settle(tester);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('directions in a wide window', (tester) async {
    await pumpApp(
      tester,
      size: const Size(1280, 820),
      route: '/directions',
      extra: const DirectionsAsk(to: gate),
    );
    await until(tester, find.textContaining('Fastest', findRichText: true));
    await tester.pump(const Duration(seconds: 4)); // timetables from far have three seconds
    expect(tester.takeException(), isNull);
  });

  testWidgets('a place without streets offline is said calmly', (tester) async {
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    box
        .read(routerProvider)
        .push(
          '/directions',
          extra: const DirectionsAsk(
            to: Spot(at: (2.35, 48.85), name: 'Paris'),
          ),
        );
    await settle(tester, rounds: 20);
    expect(find.text('Start'), findsNothing);
    expect(find.textContaining('No streets are saved'), findsWidgets, reason: wordsOf(tester));
    expect(tester.takeException(), isNull);
  });

  testWidgets('stops: a better order is found, one that is held stays', (tester) async {
    final box = await pumpApp(
      tester,
      route: '/directions',
      extra: const DirectionsAsk(to: market, stops: [gate, lane]),
    );
    await until(tester, find.textContaining('Fastest', findRichText: true));
    await tester.tap(find.bySemanticsLabel('Best order for many stops').first);
    await settle(tester);
    expect(find.text('Use this order'), findsOneWidget);
    List<double> tops() => [
      for (final n in ['India Gate', 'Church', 'Bengali Market']) tester.getTopLeft(find.text(n).last).dy,
    ];
    expect(tops()[0], lessThan(tops()[1]));
    await see(tester, find.text('Find the best order'));
    await tester.tap(find.text('Find the best order'));
    await settle(tester, rounds: 20);
    expect(find.textContaining('saved'), findsOneWidget);
    await tester.tap(find.text('Use this order'));
    await settle(tester, rounds: 20);
    expect(find.byType(DirectionsPage), findsOneWidget);
    expect(box.read(mapProvider).drawn['route'], isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('avoid: a switch stays, an area is taken away again', (tester) async {
    final box = await pumpApp(tester, route: '/directions/avoid');
    await tester.tap(find.text('Toll roads'));
    await settle(tester);
    expect(box.read(settingsProvider.notifier).get(avoidSetting), ['tolls']);
    box.read(settingsProvider.notifier).put(keptAreas, [
      [
        [77.20, 28.62],
        [77.21, 28.62],
        [77.21, 28.63],
      ],
    ]);
    await settle(tester);
    expect(find.byType(AvoidPage), findsOneWidget);
    await see(tester, find.text('Area 1'));
    await tester.tap(find.byWidgetPredicate((x) => x is YfIconButton && x.label == 'Take area 1 away'));
    await settle(tester);
    expect(find.text('Area 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('when: be there by a time says when to leave', (tester) async {
    await pumpApp(
      tester,
      route: '/directions',
      extra: const DirectionsAsk(to: gate),
    );
    await until(tester, find.textContaining('Fastest', findRichText: true));
    await see(tester, find.text('Leave now'));
    await tester.tap(find.text('Leave now'));
    await settle(tester);
    await tester.tap(find.text('Be there by'));
    await settle(tester, rounds: 20);
    expect(find.textContaining(RegExp('Leave at \\d')), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Back').last);
    await settle(tester);
    expect(find.textContaining('There by'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the fare of a taxi is said with its source', (tester) async {
    await pumpApp(
      tester,
      route: '/directions',
      extra: const DirectionsAsk(to: gate),
    );
    await until(tester, find.textContaining('Fastest', findRichText: true));
    await see(tester, find.text('Compared with a taxi'));
    await tester.tap(find.text('Compared with a taxi'));
    await settle(tester);
    expect(find.textContaining('₹'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('files: one is opened, followed and kept', (tester) async {
    final box = await pumpApp(tester);
    final f = File('${Directory.systemTemp.path}/yfgo ride.gpx')..writeAsStringSync(_gpx);
    addTearDown(f.deleteSync);
    box.read(routerProvider).push('/file', extra: OpenedFile(f.path, 'ride.gpx'));
    await until(tester, find.text('Follow it'));
    expect(find.text('Tea'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await settle(tester);
    final rows = await tester.runAsync(() => box.read(dbProvider).all(Table.tracks));
    expect(rows, hasLength(1));
    await tester.tap(find.text('Follow it'));
    await settle(tester, rounds: 20);
    expect(find.text('Start'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('files: a broken one is said', (tester) async {
    final box = await pumpApp(tester);
    final f = File('${Directory.systemTemp.path}/broken.gpx')..writeAsStringSync('<gpx><trk><tr');
    addTearDown(f.deleteSync);
    box.read(routerProvider).push('/file', extra: OpenedFile(f.path, 'broken.gpx'));
    await settle(tester);
    expect(find.text('Follow it'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

const _gpx = '''
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
<wpt lat="28.6300" lon="77.2170"><name>Tea</name></wpt>
<trk><name>Morning</name><trkseg>
<trkpt lat="28.63105" lon="77.21640"/><trkpt lat="28.6290" lon="77.2168"/><trkpt lat="28.6260" lon="77.2175"/>
<trkpt lat="28.6230" lon="77.2183"/><trkpt lat="28.6200" lon="77.2190"/>
</trkseg></trk></gpx>
''';
