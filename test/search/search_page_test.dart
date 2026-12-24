import 'package:material_ui/material_ui.dart' show TextField;
import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';

import '../app.dart';

Future<void> type(WidgetTester t, String s) async {
  await t.enterText(find.byType(TextField), s);
  await settle(t, rounds: 14);
}

String at(dynamic box) => box.read(routerProvider).state.uri.toString();

void main() {
  testWidgets('find-1: the field opens search, and a place, a street, a kind and a tool are found', (t) async {
    final box = await pumpApp(t);
    await t.tap(find.text('Where to?'));
    await settle(t);
    expect(find.byType(TextField), findsOneWidget);
    await type(t, 'india gate');
    expect(find.textContaining('India Gate', findRichText: true), findsWidgets);
    await type(t, 'cha');
    expect(find.textContaining('within 1.5 km'), findsWidgets);
    await type(t, 'janpath');
    expect(find.textContaining('Street', findRichText: true), findsWidgets);
    await type(t, 'draw where');
    expect(find.text('Draw where to look'), findsOneWidget);
    await type(t, '28.6129, 77.2295');
    expect(find.text('This point'), findsOneWidget);
    // The marks are on the map.
    expect(box.read(mapProvider).drawn.containsKey('pins'), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('smart-7 and typing quickly: only the answer to the last letter is shown', (t) async {
    await pumpApp(t, route: '/search');
    const word = 'connaught place metro';
    for (var i = 1; i <= word.length; i++) {
      await t.enterText(find.byType(TextField), word.substring(0, i));
      await t.pump(const Duration(milliseconds: 4));
    }
    await t.enterText(find.byType(TextField), 'wenger');
    await settle(t, rounds: 20);
    expect(find.textContaining('Wenger', findRichText: true), findsWidgets);
    expect(find.textContaining('Rajiv Chowk', findRichText: true), findsNothing);
  });

  testWidgets('smart-6: a chain has one row that opens to its branches', (t) async {
    await pumpApp(t, route: '/search');
    await type(t, 'starbucks');
    final row = find.textContaining('near you', findRichText: true);
    expect(row, findsOneWidget);
    final before = find.textContaining('Starbucks', findRichText: true).evaluate().length;
    await t.tap(row);
    await settle(t);
    await settle(t);
    expect(find.textContaining('Starbucks', findRichText: true).evaluate().length, greaterThan(before + 3));
  });

  testWidgets('find-3: what was understood goes with a tap', (t) async {
    await pumpApp(t, route: '/search');
    await type(t, 'pharmacy open now');
    expect(find.text('Open now'), findsOneWidget);
    await t.tap(find.text('Open now'));
    await settle(t);
    expect(find.text('Open now'), findsNothing);
  });

  testWidgets('find-14: last searches, pinned and forgotten', (t) async {
    final box = await pumpApp(t);
    box.read(recents).add(words: 'samosa').ignore();
    await untilTrue(t, () => box.read(recentsProvider).length == 1);
    box
        .read(recents)
        .add(
          spot: const Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight'),
        )
        .ignore();
    await untilTrue(t, () => box.read(recentsProvider).length == 2);
    box.read(routerProvider).push('/search');
    await settle(t);
    expect(find.text('Last time'), findsOneWidget);
    expect(find.text('samosa'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Pin').last);
    await settle(t);
    expect(find.bySemanticsLabel('Unpin'), findsOneWidget);
    await t.tap(find.byIcon(Ph.trash));
    await settle(t);
    await t.tap(find.text('Forget all'));
    await settle(t);
    await untilTrue(t, () => box.read(recentsProvider).length == 1);
    expect(box.read(recentsProvider).single.pinned, isTrue);
    box.read(settingsProvider.notifier).put(keepSearches, false);
    box.read(recents).add(words: 'secret').ignore();
    await settle(t);
    expect(box.read(recentsProvider).length, 1);
  });

  testWidgets('find-15: your own name for a place is found first', (t) async {
    final box = await pumpApp(t);
    box.read(yourPlaces).set(const Spot(at: (77.2205, 28.6290), name: 'Block 7'), {'own': 'the good dosa'}).ignore();
    await untilTrue(t, () => box.read(yourPlacesProvider).isNotEmpty);
    box.read(routerProvider).push('/search');
    await settle(t);
    await type(t, 'good dosa');
    expect(find.textContaining('the good dosa', findRichText: true), findsWidgets);
  });

  testWidgets('smart-16: holding a result says why it is there', (t) async {
    await pumpApp(t, route: '/search');
    await type(t, 'india gate');
    await t.longPress(find.textContaining('India Gate', findRichText: true).first);
    await settle(t);
    expect(find.textContaining('It is here because'), findsOneWidget);
    expect(find.text('Learn from what I open'), findsOneWidget);
  });

  testWidgets('no result is no dead end', (t) async {
    await pumpApp(t, route: '/search');
    await type(t, 'xqztvw');
    expect(find.text('Nothing with that name here.'), findsOneWidget);
    expect(find.text('Look in a wider area'), findsOneWidget);
  });

  testWidgets('a house number that nobody wrote down gives its street', (t) async {
    await pumpApp(t, route: '/search');
    await type(t, '12 janpath');
    expect(find.textContaining('This number is not in the map'), findsOneWidget);
  });

  testWidgets('picking gives the place back', (t) async {
    final box = await pumpApp(t);
    Spot? got;
    box.read(routerProvider).push<Spot>('/pick?title=Where%20from%3F').then((s) => got = s);
    await settle(t);
    expect(find.text('Where from?'), findsOneWidget);
    await type(t, 'india gate');
    await t.tap(find.textContaining('India Gate', findRichText: true).first);
    await settle(t);
    expect(got?.name, 'India Gate');
  });

  for (final s in const [Size(320, 568), Size(844, 390), Size(1280, 820)]) {
    testWidgets('all states fit at $s with large words', (t) async {
      await pumpApp(t, size: s, words: 1.6, route: '/search');
      for (final q in ['', 'cha', 'starbucks', 'cafes within 5 min walk of a metro', 'xqztvw', 'home']) {
        await type(t, q);
        expect(t.takeException(), isNull, reason: q);
      }
    });
  }

  testWidgets('the field and three results stand above the keyboard on the smallest phone', (t) async {
    await pumpApp(t, size: const Size(320, 568), route: '/search');
    t.view.viewInsets = const FakeViewPadding(bottom: 260 * 2);
    addTearDown(t.view.reset);
    await type(t, 'india gate');
    final top = 568.0 - 260;
    expect(t.getRect(find.byType(TextField)).bottom, lessThan(top));
    final rows = find.textContaining('India Gate', findRichText: true).evaluate().length;
    expect(rows, greaterThanOrEqualTo(3));
    final third = find.textContaining(RegExp(r', [\d.]+ k?m'), findRichText: true).at(2);
    expect(t.getRect(third).top, lessThan(top));
  });
}
