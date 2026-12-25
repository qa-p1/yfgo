import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/db/db.dart' show Table, dbProvider;
import 'package:yfgo/core/learn.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/directions/directions_page.dart';
import 'package:yfgo/router.dart';

import '../app.dart';

const home = Spot(at: (77.2295, 28.6129), name: 'Our house', kind: 'house', source: 'you');

void main() {
  testWidgets('home away from home is the first chip with its time, and two taps start', (tester) async {
    final box = await pumpApp(tester);
    expect(find.text('Home'), findsOneWidget, reason: 'the chip that asks for home');
    await tester.runAsync(() => box.read(yourPlaces).role(home, 'home'));
    await settle(tester, rounds: 30);
    final chip = find.textContaining(RegExp(r'^Home, \d+ min$'));
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await settle(tester);
    expect(find.byType(DirectionsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('a habit becomes a card, it can be sent away, and never comes back for that place', (tester) async {
    final box = await pumpApp(tester);
    final learn = box.read(learnProvider);
    await tester.runAsync(() async {
      await box.read(yourPlaces).role(home, 'home');
      for (var i = 1; i < 16; i++) {
        await learn.went(home, from: delhi, when: Clock.unix - i * 86400);
      }
    });
    await settle(tester, rounds: 30);
    final card = find.textContaining(RegExp(r'^Home in \d+ min$'));
    expect(card, findsOneWidget);
    expect(find.textContaining('times before at this hour'), findsOneWidget);
    final x = find.byWidgetPredicate((e) => e is YfIconButton && e.label == 'Not now');
    await tester.dragFrom(tester.getCenter(find.text('Where to?')), const Offset(0, -420));
    await settle(tester);
    await tester.tap(x);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(card, findsNothing);
    await tester.tap(find.text('Never this place'));
    await settle(tester, rounds: 20);
    await tester.runAsync(() async {
      final l = await box.read(dbProvider).all(Table.learnt);
      expect(l.where((r) => r['is'] == 'trip'), isEmpty);
    });
    expect(find.textContaining(RegExp(r'^Home, ')), findsNothing);
  });

  testWidgets('switched off, it guesses nothing from trips', (tester) async {
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(learnSetting, false);
    await tester.runAsync(() async => box.read(learnProvider).went(home, from: delhi));
    await tester.runAsync(() async => expect(await box.read(dbProvider).all(Table.learnt), isEmpty));
  });

  testWidgets('"take me home" from a shortcut sets off at once', (tester) async {
    final box = await pumpApp(tester);
    await tester.runAsync(() => box.read(yourPlaces).role(home, 'home'));
    box.read(routerProvider).push('/go?to=home&start=1');
    await settle(tester, rounds: 40);
    expect(box.read(routerProvider).state.uri.path, '/guide');
    await tester.pumpWidget(const SizedBox());
  });
}
