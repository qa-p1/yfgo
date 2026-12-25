import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/db/db.dart' hide Row;
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/tell.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/saved/remind.dart';

import '../app.dart';
import '../net.dart';

const _gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight', source: 'you');
const _tea = Spot(at: (77.2170, 28.6320), name: 'Tea corner', kind: 'cafe', source: 'you');
const _far = Spot(at: (77.4000, 28.9000), name: 'Hill cafe', kind: 'cafe', source: 'you');

void main() {
  tearDown(() => Tell.kept = null);

  testWidgets('saved-1, saved-3: a list is made from a place, and the place gets stars and tags', (t) async {
    final box = await pumpApp(
      t,
      size: const Size(390, 1500),
      overrides: [FakeNet().override],
      route: '/saved/choose',
      extra: _gate,
    );
    await t.tap(find.bySemanticsLabel('4 stars'));
    await untilTrue(t, () => box.read(yourPlacesProvider).singleOrNull?.rating == 4);
    await t.enterText(find.byType(TextField), '#Quiet');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await untilTrue(t, () => box.read(yourPlacesProvider).single.tags.contains('Quiet'));
    expect(find.text('Quiet'), findsOneWidget);
    await t.runAsync(() => box.read(placeLists).make('With mum', icon: 'coffee'));
    await until(t, find.text('With mum'));
    await t.tap(find.text('With mum'));
    await untilTrue(t, () => box.read(yourPlacesProvider).single.lists.length == 1);
    final y = box.read(yourPlacesProvider).single;
    expect((y.saved, y.rating, y.tags.single), (true, 4, 'Quiet'));
    box.read(routerProvider).go('/saved');
    await until(t, find.text('With mum'));
    await t.tap(find.text('With mum'));
    await until(t, find.text('India Gate'));
  });

  test('saved-3: a list that fills itself takes what fits', () async {
    final db = Db.memory();
    for (final (s, rating, tags) in [
      (_tea, 5, ['quiet']),
      (_far, 5, <String>[]),
      (_gate, 3, <String>[]),
    ]) {
      await db.put(Table.places, {'spot': s.toJson(), 'saved': true, 'rating': rating, 'tags': tags});
    }
    final all = [for (final r in await db.all(Table.places)) YourPlace(r)];
    List<String> fits(ListRule r) => [
      for (final y in all)
        if (r.fits(y, delhi, groupOf: (k) => k == 'cafe' ? 'food' : 'sight')) y.spot.name,
    ]..sort();
    expect(fits(const ListRule(rating: 4)), ['Hill cafe', 'Tea corner']);
    expect(fits(const ListRule(kinds: ['food'], within: 2000)), ['Tea corner']);
    expect(fits(const ListRule(tag: 'QUIET')), ['Tea corner']);
    expect(fits(const ListRule(been: true)), isEmpty);
    expect(ListRule.fromJson(const ListRule(kinds: ['food'], within: 2000, been: false).toJson()).been, isFalse);
    await db.close();
  });

  testWidgets('saved-4: a reminder rings once at its place, and stands in the list as done', (t) async {
    Tell.kept = [];
    final box = await pumpApp(t, overrides: [FakeNet().override], route: '/remind', size: const Size(390, 1200));
    expect(find.text('Nothing to remember yet.'), findsOneWidget);
    final watch = box.read(remindWatch);
    await t.runAsync(
      () => box.read(dbProvider).put(Table.alerts, {
        'is': 'remind',
        'words': 'Buy tea',
        'spot': _tea.toJson(),
        'near': 30,
      }),
    );
    await until(t, find.text('Buy tea'));
    await settle(t);
    expect(box.read(meProvider).at, delhi);
    // Somewhere else nothing rings.
    await t.runAsync(() => watch.at(_gate.at));
    expect(Tell.kept, isEmpty);
    await t.runAsync(() => watch.at(_tea.at));
    await until(t, find.textContaining('done'));
    await t.runAsync(() => watch.at(_tea.at));
    expect(Tell.kept!.where((k) => k.$3 == 'Buy tea').length, 1);
  });

  testWidgets('every page of Saved holds with the largest words on the smallest phone, and on a computer', (t) async {
    for (final size in const [Size(320, 568), Size(1440, 900)]) {
      final box = await pumpApp(t, overrides: [FakeNet().override], size: size, words: 1.6, route: '/saved');
      await t.runAsync(() async {
        await box.read(yourPlaces).set(_gate, {
          'saved': true,
          'note': 'Go at sunset, with the whole family',
          'rating': 5,
        });
        await box.read(placeLists).make('Places with a long name for a rainy day');
      });
      for (final to in ['/saved/list', '/saved/homes', '/remind', '/remind/new']) {
        box.read(routerProvider).push(to);
        await settle(t);
        expect(t.takeException(), isNull, reason: '$to at $size');
        box.read(routerProvider).pop();
        await settle(t, rounds: 4);
      }
      box.read(routerProvider).push('/saved/choose', extra: _gate);
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.byType(YfField), findsWidgets);
    }
  });
}
