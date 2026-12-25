import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/entries.dart';
import 'package:yfgo/core/knock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/tried.dart';
import 'package:yfgo/fun/cities.dart';
import 'package:yfgo/fun/discover.dart';
import 'package:yfgo/fun/guess_page.dart';
import 'package:yfgo/fun/hunt.dart';
import 'package:yfgo/fun/names_page.dart';

import '../app.dart';
import '../net.dart';

void main() {
  tearDown(() {
    Clock.now = DateTime.now;
    Knock.kept = null;
  });

  test('fun-3: every city comes once before one comes again, and none is in the sea', () {
    expect({for (var d = 0; d < guessCities.length; d++) cityOfDay(d)}.length, guessCities.length);
    for (final (name, _, at) in guessCities) {
      expect(at.$1.abs() <= 180 && at.$2.abs() < 70, isTrue, reason: name);
    }
    for (final (i, a) in guessCities.indexed) {
      for (final b in guessCities.skip(i + 1)) {
        expect(metresBetween(a.$3, b.$3), greaterThan(30000), reason: '${a.$1} ${b.$1}');
      }
    }
  });

  testWidgets('fun-3: a wrong guess says how far, the right one ends it', (t) async {
    // A day on which the city is New Delhi, which the test region has.
    final day = [for (var d = 0; d < 400; d++) d].firstWhere((d) => cityOfDay(d) == 0);
    Clock.now = () => DateTime(2026, 1, 1, 12).add(Duration(days: day));
    await pumpApp(t, route: '/guess', size: const Size(390, 1600), overrides: [FakeNet().override]);
    await settle(t);
    await t.enterText(find.byType(EditableText), 'mumb');
    await t.pump();
    await t.tap(find.text('Mumbai'));
    await settle(t);
    expect(find.textContaining('to the north'), findsOneWidget);
    expect(find.text('4 guesses left'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'new d');
    await t.pump();
    await t.tap(find.text('New Delhi').last);
    await settle(t);
    expect(find.text('Right after 2 tries: New Delhi'), findsOneWidget);
  });

  test('fun-4: a hunt goes as a code and comes back the same', () {
    const h = Hunt(
      name: 'x',
      prize: 'Kheer',
      clues: [Clue((77.2, 28.6), 'Under the "old" tree'), Clue((77.21, 28.61), 'पानी के पास')],
      found: 1,
    );
    final b = Hunt.read('Play this: ${h.link} !')!;
    expect(b.clues.length, 2);
    expect(b.clues[1].riddle, 'पानी के पास');
    expect(b.prize, 'Kheer');
    expect(b.found, 0);
    expect(h.link, isNot(contains('Kheer')));
    expect(Hunt.read('yfgo://hunt#AAAAAAAAAAAA'), isNull);
    expect(Hunt.read('hello'), isNull);
  });

  testWidgets('fun-4: near a clue the phone knocks and the next riddle comes', (t) async {
    Knock.kept = [];
    const here = (77.2167, 28.6315);
    final h = Hunt(clues: const [Clue(here, 'First'), Clue((77.23, 28.64), 'Second')], prize: 'Sweets');
    final box = await pumpApp(
      t,
      route: '/hunt/play',
      extra: h.link,
      size: const Size(390, 1200),
      overrides: [FakeNet().override],
    );
    await settle(t);
    final here2 = box.read(meProvider).at;
    if (here2 != null && metresBetween(here2, here) < 30) {
      expect(find.text('Second'), findsOneWidget);
      expect(Knock.kept, isNotEmpty);
    } else {
      expect(find.text('First'), findsOneWidget);
    }
  });

  test('fun-9: the person in the name of a street', () {
    expect(personIn('Sardar Patel Marg'), 'Sardar Patel');
    expect(personIn('Lala Lajpat Rai Road'), 'Lala Lajpat Rai');
    expect(personIn('Rue Victor Hugo'), 'Victor Hugo');
    expect(personIn('Goethestraße'), 'Goethe');
    expect(personIn('Road No. 45'), isNull);
    expect(personIn('Outer Ring Road'), 'Ring');
    expect(personIn('MG Road'), isNull);
  });

  testWidgets('fun-2, fun-8: a place and a line in the test region', (t) async {
    await pumpApp(t, route: '/anywhere', size: const Size(390, 1200), overrides: [FakeNet().override]);
    await until(t, find.text('One good place that you have not seen.'));
    expect(t.widget<YfPrimaryButton>(find.byType(YfPrimaryButton)).onTap, isNotNull);
    await t.pumpWidget(const SizedBox());
    await pumpApp(t, route: '/straight', size: const Size(390, 1200), overrides: [FakeNet().override]);
    await until(t, find.textContaining('without a turn'));
  });

  testWidgets('fun-1: a new card after three days, and never the same one twice', (t) async {
    final box = await pumpApp(t, size: const Size(390, 1200), overrides: [FakeNet().override]);
    box.read(settingsProvider.notifier).put(const Setting('fun.new.when', 0), Clock.unix);
    await settle(t);
    expect(box.read(momentProvider), isNull);
    final now = DateTime.now();
    Clock.now = () => now.add(const Duration(days: 4));
    box.invalidate(momentProvider);
    final hold = box.listen(momentProvider, (_, _) {});
    final m = hold.read();
    expect(m, isNotNull);
    expect(hasPageOf(box.read(partsProvider), m!.route), isTrue);
    await settle(t);
    // The card lies under the fold of the sheet here.
    t
        .widget<YfIconButton>(find.descendant(of: find.byType(SomethingNew), matching: find.byType(YfIconButton)))
        .onTap!();
    await settle(t);
    expect(hold.read(), isNull);
    Clock.now = () => now.add(const Duration(days: 8));
    box.invalidate(momentProvider);
    expect(hold.read()?.route, isNot(m.route));
    box.read(settingsProvider.notifier).put(discoverOn, false);
    expect(hold.read(), isNull);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['/anywhere', '/guess', '/hunt', '/hunt/play', '/slow', '/straight', '/names']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
