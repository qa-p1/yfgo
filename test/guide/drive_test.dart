import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/guide.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/stop.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/knock.dart';
import 'package:yfgo/core/learn.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/ui/colours.dart';
import 'package:yfgo/guide/drive_page.dart';
import 'package:yfgo/guide/guide_service.dart';
import 'package:yfgo/core/parked.dart';
import 'package:yfgo/guide/parts.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';

const gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight', source: 'you');

List<Point> drive(String name) => [
  for (final m in RegExp(
    'lat="([-0-9.]+)" lon="([-0-9.]+)"',
  ).allMatches(File('test/data/drives/$name.gpx').readAsStringSync()))
    (double.parse(m[2]!), double.parse(m[1]!)),
];

/// Positions each second along a line, as a sensor gives them.
List<Here> fixes(List<Point> l, double speed, {double start = 0}) {
  final out = <Here>[];
  var t = start, left = 0.0;
  for (var i = 1; i < l.length; i++) {
    final d = metresBetween(l[i - 1], l[i]), b = bearingTo(l[i - 1], l[i]);
    var m = left;
    while (m < d) {
      out.add(Here(goFrom(l[i - 1], b, m), when: t, off: 5, speed: speed, heading: b));
      t += 1;
      m += speed;
    }
    left = m - d;
  }
  return out;
}

void main() {
  late double clock;
  setUp(() {
    Voice.kept = [];
    Knock.kept = [];
    Tell.kept = [];
    clock = DateTime.now().millisecondsSinceEpoch / 1000;
  });
  tearDown(() {
    Voice.kept = null;
    Knock.kept = null;
    Tell.kept = null;
  });

  Future<Going> way(
    WidgetTester tester,
    dynamic box, {
    YfBy by = YfBy.car,
    Point to = (77.2295, 28.6129),
    Spot? spot,
  }) async {
    late Going g;
    await tester.runAsync(() async {
      final l = await (box.read(wayFinderProvider) as WayFinder).find(
        WayAsk(stops: [delhi, to], by: by, most: 1),
        YfStop(),
      );
      g = Going(way: l.first, to: spot ?? gate);
    });
    return g;
  }

  /// Plays positions as fast as the core takes them.
  Future<void> play(WidgetTester tester, dynamic box, List<Here> l, {bool Function()? until}) async {
    for (final (i, h) in l.indexed) {
      await tester.runAsync(() async {
        box.read(meProvider.notifier).hear(h);
        await Future<void>.delayed(const Duration(milliseconds: 4));
      });
      if (i % 5 == 0) await tester.pump(const Duration(milliseconds: 16));
      if (until?.call() ?? false) return;
    }
    await tester.pump(const Duration(milliseconds: 16));
  }

  testWidgets('a whole drive: turns, words, the end, the car is kept, the streets are learnt', (tester) async {
    final box = await pumpApp(tester);
    final g = await way(tester, box);
    box.read(routerProvider).push('/guide', extra: g);
    await settle(tester);
    expect(find.byType(TurnCard), findsOneWidget);
    final l = fixes(drive('gate'), 11, start: clock);
    await play(tester, box, l.take(l.length ~/ 2).toList());
    final v = box.read(guideProvider)!;
    expect(v.now!.gone, closeTo(g.way.metres / 2, 120));
    expect(v.way, g.way, reason: 'nothing went wrong, so it is the same way');
    expect(find.byType(SpeedCard), findsOneWidget);
    expect(box.read(mapProvider).drawn['route'], isNotNull);
    expect(tester.takeException(), isNull);

    // The sheet goes up and shows more.
    await tester.tap(find.bySemanticsLabel('More'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(tester.getTopLeft(find.text('Voice')).dy, lessThan(700));

    await play(tester, box, l.skip(l.length ~/ 2).toList());
    await play(tester, box, [for (var i = 0; i < 5; i++) Here(l.last.at, when: l.last.when + i, off: 5, speed: 0)]);
    await settle(tester);
    expect(box.read(guideProvider)!.arrived, isTrue);
    expect(find.text('You are there'), findsOneWidget);
    expect(Voice.kept!.first.toLowerCase(), startsWith('head '));
    expect(
      Voice.kept!.join('|').toLowerCase(),
      allOf(contains('tolstoy marg'), contains('janpath'), contains('arrived')),
    );
    expect(box.read(parkedProvider), isNotNull);
    expect(metresBetween(box.read(parkedProvider)!.at, l.last.at), lessThan(30));
    final learnt = await tester.runAsync(() => box.read(learnProvider).streets(YfBy.car, clock.round()));
    expect(learnt, isNotEmpty);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(box.read(guideProvider), isNull);
    expect(find.text('Where to?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with the screen off, when nothing is drawn, the voice goes on and a wrong turn gives a new way', (
    tester,
  ) async {
    final box = await pumpApp(tester);
    final g = await way(tester, box);
    box.read(routerProvider).push('/guide', extra: g);
    await settle(tester);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    Voice.kept!.clear();
    await tester.runAsync(() async {
      for (final h in fixes(drive('wrong'), 11, start: clock)) {
        box.read(meProvider.notifier).hear(h);
        await Future<void>.delayed(const Duration(milliseconds: 6));
        if ((box.read(guideProvider)?.version ?? 0) > 0) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    expect(Voice.kept, isNotEmpty);
    expect(box.read(guideProvider)!.version, 1);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong turn gives a new way in a second', (tester) async {
    final box = await pumpApp(tester);
    final g = await way(tester, box);
    await tester.runAsync(() => box.read(guideProvider.notifier).start(g));
    final l = fixes(drive('wrong'), 11, start: clock);
    await play(tester, box, l, until: () => box.read(guideProvider)!.version > 0);
    final v = box.read(guideProvider)!;
    expect(v.version, 1);
    expect(v.going.to.title, 'India Gate');
    expect(metresBetween(v.way.line.last, gate.at), lessThan(250));
    expect(Voice.kept!.join('|').toLowerCase(), contains('new route'));
    // How long it takes from the wrong place.
    final h = box.read(meProvider).here!;
    await tester.runAsync(() async {
      final w = Stopwatch()..start();
      await box.read(guideProvider.notifier).goBy(Spot(at: goFrom(h.at, 90, 400), source: 'you'));
      expect(w.elapsedMilliseconds, lessThan(1000));
    });
    expect(box.read(guideProvider)!.stopsLeft, hasLength(1));
    await tester.runAsync(() => box.read(guideProvider.notifier).skipStop());
    expect(box.read(guideProvider)!.stopsLeft, isEmpty);
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
  });

  testWidgets('the app was killed: the way is still there', (tester) async {
    final box = await pumpApp(tester);
    final g = await way(tester, box);
    await tester.runAsync(() => box.read(guideProvider.notifier).start(g));
    final l = fixes(drive('gate'), 11, start: clock);
    await play(tester, box, l.take(100).toList());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    final gone = box.read(guideProvider)!.now!.gone;
    expect(File('${Folder.root.path}/guide/going.json').existsSync(), isTrue);
    box.invalidate(guideProvider); // the memory is gone, the files are not
    expect(box.read(guideProvider), isNull);
    final on = await tester.runAsync(() => box.read(guideProvider.notifier).goOn());
    expect(on, isTrue);
    await play(tester, box, l.skip(100).take(3).toList());
    final v = box.read(guideProvider)!;
    expect(v.going.to.title, 'India Gate');
    expect(v.now!.gone, closeTo(gone, 120));
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
    await untilTrue(tester, () => !File('${Folder.root.path}/guide/going.json').existsSync());
  });

  testWidgets('on foot the phone knocks, and there is no speed', (tester) async {
    Tell.kept = [];
    addTearDown(() => Tell.kept = null);
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(watchSetting, true);
    const cafe = Spot(at: (77.2230, 28.6270), name: 'Cafe', source: 'you');
    final g = await way(tester, box, by: YfBy.walk, to: cafe.at, spot: cafe);
    box.read(routerProvider).push('/guide', extra: g);
    await settle(tester);
    final all = fixes(drive('walk'), 2.4, start: clock);
    await play(tester, box, all.take(all.length * 2 ~/ 3).toList());
    expect(find.byType(SpeedCard), findsNothing);
    expect(Knock.kept, isNotEmpty);
    // The watch got the turns as notices, and at the end they are gone.
    expect(Tell.kept!.map((k) => k.$1).toSet(), {TellId.turn});
    expect(Tell.kept!.first.$3, isNotEmpty);
    await play(tester, box, all.skip(all.length * 2 ~/ 3).toList());
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
    expect(Tell.kept, isEmpty);
  });

  testWidgets('every page of guidance holds in light hands, sideways and with the largest words', (tester) async {
    for (final (size, words) in [
      (const Size(320, 568), 1.6),
      (const Size(844, 390), 1.0),
      (const Size(1280, 820), 1.0),
    ]) {
      final box = await pumpApp(tester, size: size, words: words);
      final g = await way(tester, box);
      box.read(routerProvider).push('/guide', extra: g);
      await settle(tester);
      await play(tester, box, fixes(drive('gate'), 11, start: clock).take(30).toList());
      expect(find.byType(DrivePage), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'guide $size');
      for (final (page, extra) in <(String, Object?)>[
        ('/car', null),
        ('/guide/voice', null),
        ('/parked', null),
        ('/parking', gate),
        ('/rain', g.way),
      ]) {
        box.read(routerProvider).push(page, extra: extra);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$page $size');
        box.read(routerProvider).pop();
        await settle(tester, rounds: 4);
      }
      await tester.runAsync(() => box.read(guideProvider.notifier).stop());
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the screen for the car: four large buttons, quiet and mirrored', (tester) async {
    final box = await pumpApp(tester, size: const Size(844, 390));
    await tester.runAsync(() async {});
    final g = await way(tester, box);
    await tester.runAsync(() => box.read(guideProvider.notifier).start(g));
    await play(tester, box, fixes(drive('gate'), 11, start: clock).take(10).toList());
    box.read(routerProvider).push('/car');
    await settle(tester);
    for (final l in ['Close', 'Quiet', 'Add a stop', 'Mirror']) {
      final f = find.byWidgetPredicate((x) => x is YfPress && x.label == l);
      expect(tester.getSize(f).shortestSide, greaterThanOrEqualTo(72), reason: l);
    }
    expect(box.read(nightProvider), isTrue);
    await tester.tap(find.byWidgetPredicate((x) => x is YfPress && x.label == 'Quiet'));
    await settle(tester);
    expect(box.read(settingsProvider.notifier).get(speakerSetting), 'silent');
    await tester.tap(find.byWidgetPredicate((x) => x is YfPress && x.label == 'Speak'));
    await settle(tester);
    expect(box.read(settingsProvider.notifier).get(speakerSetting), 'natural');
    await tester.tap(find.byWidgetPredicate((x) => x is YfPress && x.label == 'Close'));
    await settle(tester);
    expect(box.read(nightProvider), isFalse);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
  });

  testWidgets('lanes are said and shown', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lookOf(yfgoLight),
        home: Builder(
          builder: (context) => const Lanes([
            YfLane(arrows: [YfArrow.left], good: true),
            YfLane(arrows: [YfArrow.through, YfArrow.right], good: false),
          ]),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Lanes for you, from the left: 1 of 2'), findsOneWidget);
  });

  test('a warning is only shown when it matters', () {
    const a = YfAlert(kind: YfAlertKind.zebra, lon: 0, lat: 0, metres: 400);
    const b = YfAlert(kind: YfAlertKind.camera, lon: 0, lat: 0, metres: 500);
    expect(AlertPill.next(const [a, b]), b);
    expect(AlertPill.next(const [a]), isNull);
  });
}
