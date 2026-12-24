import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Slider;
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/stop.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/knock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/speak.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/steps.dart';
import 'package:yfgo/guide/drive_page.dart';
import 'package:yfgo/guide/guide_service.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/walk/rounds.dart';
import 'package:yfgo/world/tales.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';
import '../net.dart';

const gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight', source: 'you');

/// Wikipedia as it is recorded in `test/data/answers`.
FakeNet wikipedia() => FakeNet({
  'en.wikipedia.org': (FakeAsk a) {
    final name = '${a.uri.host}${a.uri.path}'.replaceAll(RegExp(r'[^A-Za-z0-9.-]+'), '_');
    final f = File('test/data/answers/$name.json');
    return f.existsSync() ? f : 404;
  },
});

void main() {
  setUp(() {
    Voice.kept = [];
    Knock.kept = [];
  });
  tearDown(() {
    Voice.kept = null;
    Knock.kept = null;
    Speak.room = () => double.infinity;
  });

  Here at(Point p, {double heading = -1}) =>
      Here(p, when: Clock.now().millisecondsSinceEpoch / 1000, off: 5, speed: 1.4, heading: heading);

  testWidgets('a round of 40 minutes, another one, and off it goes', (tester) async {
    final box = await pumpApp(tester, route: '/walk/round');
    await until(tester, find.textContaining(' up'));
    final first = wordsOf(tester);
    await tester.tap(find.text('Another'));
    await settle(tester, rounds: 24);
    expect(wordsOf(tester), isNot(first));
    await tester.tap(find.text('Shade'));
    await settle(tester, rounds: 24);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(Slider), const Offset(-60, 0));
    await settle(tester, rounds: 24);
    await until(tester, find.textContaining(' up'));
    await tester.tap(find.text('Start'));
    await settle(tester, rounds: 20);
    expect(find.byType(DrivePage), findsOneWidget);
    final v = box.read(guideProvider)!;
    expect(v.going.home, isTrue);
    expect(metresBetween(v.way.line.first, v.way.line.last), lessThan(60));
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
  });

  testWidgets('rounds are as long as asked for, for each wish and kind', (tester) async {
    final box = await pumpApp(tester);
    await tester.runAsync(() async {
      for (final (by, wish, minutes) in [
        (YfBy.walk, YfWish.quiet, 20.0),
        (YfBy.walk, YfWish.shade, 40.0),
        (YfBy.walk, YfWish.newStreets, 60.0),
        (YfBy.walk, YfWish.short, 30.0),
        (YfBy.bike, YfWish.quiet, 25.0),
      ]) {
        final w = await box.read(roundsProvider).make(delhi, minutes * 60, by, wish, 3, YfStop());
        expect(w.seconds / 60, closeTo(minutes, minutes * 0.12), reason: '$by $wish');
      }
    });
  });

  testWidgets('without streets here and without internet it says why', (tester) async {
    final net = FakeNet()..dead = true;
    await pumpApp(tester, region: false, route: '/walk/round', overrides: [net.override]);
    await until(tester, find.textContaining('there is no connection'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the arrow says where it is, knocks when one looks there, and knows when one has arrived', (
    tester,
  ) async {
    final box = await pumpApp(tester);
    box.read(routerProvider).push('/arrow', extra: gate);
    await settle(tester);
    expect(find.text('Up on the screen is north.'), findsOneWidget);
    final b = bearingTo(delhi, gate.at);
    Future<void> look(double heading) async {
      box.read(meProvider.notifier).hear(at(delhi, heading: (heading + 360) % 360));
      await settle(tester, rounds: 4);
    }

    await look(b);
    expect(find.text('Straight ahead'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(Knock.kept, isNotEmpty);
    await look(b + 90);
    expect(find.text('To your left'), findsOneWidget);
    await look(b + 180);
    expect(find.text('Behind you'), findsOneWidget);
    Knock.kept!.clear();
    await tester.pump(const Duration(seconds: 6));
    expect(Knock.kept, isEmpty, reason: 'the wrong direction is quiet');
    box.read(meProvider.notifier).hear(at(goFrom(gate.at, 0, 5), heading: 180));
    await settle(tester);
    expect(find.text('You are there'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the guide leads past what has a story, and each tap tells one', (tester) async {
    final box = await pumpApp(tester, route: '/walk/guide', overrides: [wikipedia().override]);
    await until(tester, find.text('Start walking'));
    expect(find.text('Agrasen Ki Baoli'), findsOneWidget);
    await see(tester, find.text('Agrasen Ki Baoli'));
    await tester.tap(find.text('Agrasen Ki Baoli'));
    await settle(tester);
    expect(Voice.kept!.last, contains('step well'));
    await tester.tap(find.text('Start walking'));
    await settle(tester, rounds: 20);
    expect(find.byType(DrivePage), findsOneWidget);
    expect(box.read(talesProvider).on, isTrue);
    await tester.runAsync(() => box.read(guideProvider.notifier).stop());
  });

  testWidgets('a story is told once when one passes, and never over a turn', (tester) async {
    final box = await pumpApp(tester, overrides: [wikipedia().override]);
    const jantar = (77.2166, 28.6271);
    Future<void> walk(double from, double to) async {
      for (var m = from; m <= to; m += 9) {
        await tester.runAsync(() async {
          box.read(meProvider.notifier).hear(at(goFrom(jantar, 180, 90 - m)));
          await Future<void>.delayed(const Duration(milliseconds: 25));
        });
        await tester.pump();
      }
    }

    var room = 2.0;
    Speak.room = () => room;
    box.read(talesProvider.notifier).tell(true);
    await walk(0, 90);
    expect(Voice.kept, isEmpty, reason: 'a turn is near');
    room = 60;
    await walk(60, 180);
    expect(Voice.kept!.where((x) => x.contains('observatory')), hasLength(1));
    box.read(talesProvider.notifier)
      ..tell(false)
      ..tell(true);
    await walk(0, 180);
    expect(Voice.kept!.where((x) => x.contains('observatory')), hasLength(1), reason: 'once a month');
    box.read(talesProvider.notifier).tell(false);
  });

  testWidgets('turning around names what is in front, with a tick from its side', (tester) async {
    final box = await pumpApp(tester);
    box.read(talesProvider.notifier).face(true);
    for (final h in [90.0, 270.0]) {
      box.read(meProvider.notifier).hear(at(delhi, heading: h));
      await tester.pump(const Duration(milliseconds: 800));
      await settle(tester);
    }
    final said = Voice.kept!.where((x) => !x.startsWith('tick')).toList();
    expect(said, hasLength(2));
    expect(said.first, isNot(said.last));
    expect(said.first, matches(RegExp(r', \d+ m$')));
    expect(Voice.kept!.where((x) => x.startsWith('tick')), hasLength(2));
    box.read(talesProvider.notifier).face(false);
  });

  testWidgets('step free: every walk avoids stairs, and what nobody knows is said', (tester) async {
    final box = await pumpApp(tester, route: '/walk/free');
    await until(tester, find.textContaining('nobody wrote down'));
    await tester.tap(find.byType(YfSwitch).first);
    await settle(tester);
    expect(box.read(settingsProvider.notifier).get(wheelsSetting), isTrue);
    await tester.tap(find.text('6%'));
    expect(box.read(settingsProvider.notifier).get(steepestSetting), 6);
    await tester.tap(find.text('Food'));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('steps in place of minutes, also in directions', (tester) async {
    final box = await pumpApp(tester, route: '/walk/units');
    await tester.tap(find.text('Steps'));
    await settle(tester);
    expect(box.read(onFootProvider).how, 'steps');
    expect(find.text('Your step has 72 cm'), findsOneWidget);
    box.read(routerProvider).pop();
    await settle(tester, rounds: 6);
    box.read(routerProvider).push('/directions');
    await settle(tester, rounds: 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the length of a step is learnt from walks', (tester) async {
    final box = await pumpApp(tester);
    final l = box.read(stepLearnerProvider);
    var steps = 0;
    for (var i = 0; i < 40; i++) {
      l.place(Here(goFrom(delhi, 90, i * 10), when: i * 8, off: 6, speed: 1.3), steps);
      steps += 16;
    }
    expect(box.read(onFootProvider).step, closeTo(10 / 16, 0.02));
    l.place(Here(goFrom(delhi, 90, 9000), when: 330, off: 6, speed: 12), steps);
    expect(box.read(onFootProvider).step, closeTo(10 / 16, 0.02));
  });

  testWidgets('every page holds with the largest words on the smallest phone, and on a computer', (tester) async {
    for (final (size, words) in [(const Size(320, 568), 1.6), (const Size(1280, 820), 1.0)]) {
      final box = await pumpApp(tester, size: size, words: words, overrides: [wikipedia().override]);
      for (final (page, extra) in <(String, Object?)>[
        ('/walk/round', null),
        ('/walk/round?new=1&by=bike', null),
        ('/arrow', gate),
        ('/walk/guide', null),
        ('/walk/free', null),
        ('/walk/units', null),
      ]) {
        box.read(routerProvider).push(page, extra: extra);
        await settle(tester, rounds: 16);
        expect(tester.takeException(), isNull, reason: '$page $size');
        box.read(routerProvider).pop();
        await settle(tester, rounds: 4);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
