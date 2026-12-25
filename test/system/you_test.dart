import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/db/db.dart' hide Row;
import 'package:yfgo/core/entries.dart';
import 'package:yfgo/core/learn.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tried.dart';
import 'package:yfgo/core/words/words.dart';
import 'package:yfgo/core/yours.dart' hide learnSetting;
import 'package:yfgo/router.dart';

import '../app.dart';
import '../net.dart';

void main() {
  testWidgets('every row of You leads to its page', (t) async {
    await pumpApp(t, size: const Size(390, 2900), overrides: [FakeNet().override], route: '/you');
    await until(t, find.textContaining(' seen'));
    for (final (row, title) in [
      ('Everything it does', 'Everything it does'),
      ('Offline maps', 'Offline maps'),
      ('All tools', 'All tools'),
      ('Colours and icon', 'Colours and icon'),
      ('Units', 'Units'),
      ('Language', 'Language'),
      ('Who yfgo talked to', 'Who yfgo talked to'),
      ('About yfgo', 'About yfgo'),
    ]) {
      await t.tap(find.text(row));
      await settle(t);
      expect(find.bySemanticsLabel('Back'), findsWidgets, reason: row);
      expect(find.text(title), findsWidgets);
      await t.tap(find.bySemanticsLabel('Back').last);
      await settle(t, rounds: 6);
      expect(find.text('Your maps, your rules.'), findsOneWidget, reason: row);
    }
  });

  testWidgets('a tool is found by what it is for, and a page that was opened counts as seen', (t) async {
    final box = await pumpApp(t, size: const Size(390, 1600), overrides: [FakeNet().override], route: '/tools');
    await t.enterText(find.byType(TextField), 'shadow');
    await t.pump();
    expect(find.text('Sun and shade'), findsOneWidget);
    expect(find.text('Round trip'), findsNothing);
    await t.tap(find.text('Sun and shade'));
    await settle(t);
    expect(box.read(routerProvider).state.uri.path, '/sun');
    expect(box.read(triedProvider), contains('sky-4'));
  });

  testWidgets('features: each number of an entry is one of the list, and one can be looked for', (t) async {
    final box = await pumpApp(t, size: const Size(390, 1600), overrides: [FakeNet().override], route: '/features');
    await until(t, find.text('Driving'));
    for (final e in box.read(entriesProvider)) {
      expect(hasPageOf(box.read(partsProvider), e.route), isTrue, reason: e.route);
    }
    await t.enterText(find.byType(TextField), 'eight looks');
    await t.pump();
    expect(find.text('Eight looks'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'zzzz');
    await t.pump();
    expect(find.text('Not in the list.'), findsOneWidget);
  });

  testWidgets('private-1: who was asked is shown as it happens, and a reason can be switched off', (t) async {
    final net = FakeNet({'en.wikipedia.org': '{}'});
    final box = await pumpApp(t, size: const Size(390, 2400), overrides: [net.override], route: '/net');
    await t.runAsync(
      () => box.read(clientProvider).get(Uri.parse('https://en.wikipedia.org/x'), why: Why.story).then((_) {}),
    );
    await until(t, find.textContaining('en.wikipedia.org'));
    expect(find.textContaining('The story of a place'), findsWidgets);
    await t.tap(find.widgetWithText(YfSwitchRow, 'Reviews'));
    await settle(t, rounds: 3);
    if (!box.read(setting(netOff)).contains('review')) {
      await t.tap(find.descendant(of: find.widgetWithText(YfSwitchRow, 'Reviews'), matching: find.byType(YfSwitch)));
      await settle(t, rounds: 3);
    }
    expect(box.read(setting(netOff)), ['review']);
  });

  testWidgets('leave no trace: nothing is written down until it is off, and the start page says so', (t) async {
    final box = await pumpApp(t, size: const Size(1200, 1600), overrides: [FakeNet().override], route: '/net');
    await until(t, find.text('Leave no trace'));
    await t.tap(find.text('Leave no trace'));
    await settle(t);
    const spot = Spot(at: delhi, name: 'A place', kind: 'cafe');
    late int before, after;
    await t.runAsync(() async {
      final db = box.read(dbProvider);
      await box.read(recents).add(spot: spot);
      await box.read(learnProvider).went(spot);
      before = (await db.all(Table.searches)).length + (await db.all(Table.learnt)).length;
      await box.read(yourPlaces).set(spot, {'been': true});
    });
    expect(before, 0);
    box.read(routerProvider).go('/');
    await until(t, find.text('Leaving no trace'));
    final again = find.byWidgetPredicate((x) => x is YfIconButton && x.label == 'Write down again');
    await t.ensureVisible(again);
    await settle(t);
    await t.tap(again);
    await settle(t);
    expect(find.text('Leaving no trace'), findsNothing);
    await t.runAsync(() async {
      await box.read(recents).add(spot: spot);
      after = (await box.read(dbProvider).all(Table.searches)).length;
    });
    expect(after, 1);
  });

  testWidgets('units and language change the app at once', (t) async {
    final box = await pumpApp(t, size: const Size(390, 1600), overrides: [FakeNet().override], route: '/units');
    await t.tap(find.text('Miles'));
    await settle(t, rounds: 3);
    expect(box.read(setting(amountsSetting))['mi'], isTrue);
    addTearDown(() => Words.set('en', const {}));
    box.read(routerProvider).push('/language');
    await settle(t);
    await t.tap(find.text('Deutsch'));
    await settle(t);
    expect(Words.language, 'de');
    expect(t.takeException(), isNull);
  });

  testWidgets('every page of You holds with the largest words on the smallest phone, and on a computer', (t) async {
    for (final size in const [Size(320, 568), Size(1440, 900)]) {
      final box = await pumpApp(t, overrides: [FakeNet().override], size: size, words: 1.6, route: '/you');
      for (final to in [
        '/tools',
        '/features',
        '/net',
        '/look',
        '/units',
        '/language',
        '/about',
        '/backup',
        '/devices',
      ]) {
        box.read(routerProvider).push(to);
        await settle(t);
        expect(t.takeException(), isNull, reason: '$to at $size');
        box.read(routerProvider).pop();
        await settle(t, rounds: 4);
      }
    }
  });
}
