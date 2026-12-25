import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/fixes.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yf_kit/yf_kit.dart';

import '../app.dart';
import '../net.dart';

const osm = 'api.openstreetmap.org';

void main() {
  Object note(FakeAsk a) => {
    'properties': {'id': 77, 'status': a.uri.path.endsWith('/77.json') ? 'closed' : 'open'},
  };
  FakeNet net() => FakeNet({osm: note});
  bool sent(FakeNet n) => n.asked.any((a) => a.uri.host == osm && a.how == 'POST');

  testWidgets('fix-1, 5, 6: a missing place in three taps, on your map at once and told to OpenStreetMap', (t) async {
    final n = net();
    final box = await pumpApp(t, route: '/fix/add', size: const Size(390, 1500), overrides: [n.override]);
    await settle(t);
    await t.enterText(find.byType(EditableText).first, 'Sharma Tea Stall');
    await t.pump();
    await t.enterText(find.byType(EditableText).last, 'tea');
    await t.pump();
    await t.tap(find.text('Tea').first);
    await t.pump();
    await t.tap(find.text('Add hours and phone'));
    await t.pump();
    await t.enterText(find.byType(EditableText).at(1), 'Mon to Sat 7 am to 9 pm');
    await t.pump();
    expect(find.text('Closed'), findsOneWidget);
    await t.tap(find.widgetWithText(YfPrimaryButton, 'Add it'));
    await untilTrue(t, () => sent(n));
    await settle(t);
    expect(find.text('Sharma Tea Stall'), findsWidgets);
    final f = box.read(fixesProvider).single;
    expect(f.note, 77);
    expect(f.tags['opening_hours'], 'Mo-Sa 07:00-21:00');
    expect(f.text, contains('Missing place: tea'));
    expect(box.read(yourPlacesProvider).single.saved, isTrue);
  });

  testWidgets('fix-3, 6: other hours are on the place at once, and stay here when nobody else shall know', (t) async {
    final n = net();
    final box = await pumpApp(t, route: '/fix', size: const Size(390, 1500), overrides: [n.override]);
    await settle(t);
    const shop = Spot(at: (77.2167, 28.6315), name: 'A shop', kind: 'shop', id: 5);
    await t.runAsync(() => box.read(fixes).keep('tags', shop, tags: {'opening_hours': '24/7', 'name': 'Another shop'}));
    await t.runAsync(() => box.read(fixes).keep('gone', shop));
    await settle(t);
    final said = saidOf(box.read(fixesProvider), shop)!;
    expect(said.gone, isTrue);
    expect(fixedSpot(shop, said.tags).title, 'Another shop');
    expect(sent(n), isFalse, reason: '${[for (final a in n.asked) '${a.how} ${a.uri}']}');
    expect(find.textContaining('You said it is gone'), findsOneWidget);
    await t.runAsync(() => box.read(fixes).keep('here', shop));
    await settle(t);
    expect(saidOf(box.read(fixesProvider), shop)!.gone, isFalse);
  });

  testWidgets('fix-4: a road that is one way', (t) async {
    final n = net();
    final box = await pumpApp(
      t,
      route: '/fix/place',
      extra: const Spot(at: (77.2167, 28.6315), name: 'Janpath', kind: 'street', id: 9),
      size: const Size(390, 1500),
      overrides: [n.override],
    );
    await settle(t);
    await t.tap(find.text('It is one way'));
    await t.pump();
    expect(t.widget<YfPrimaryButton>(find.byType(YfPrimaryButton)).onTap, isNull);
    await t.enterText(find.byType(EditableText), 'Connaught Place');
    await t.pump();
    await t.tap(find.text('Change it'));
    await untilTrue(t, () => sent(n));
    await settle(t);
    expect(box.read(fixesProvider).single.text, contains('oneway=yes'));
  });

  testWidgets('fix-5: without internet a note waits and goes later', (t) async {
    final n = FakeNet({osm: 503});
    final box = await pumpApp(t, route: '/fix/note', size: const Size(390, 1200), overrides: [n.override]);
    await settle(t);
    await t.enterText(find.byType(EditableText), 'The footbridge is closed');
    await t.pump();
    await t.tap(find.text('Send it to OpenStreetMap'));
    await settle(t);
    expect(box.read(fixesProvider).single.waits, isTrue);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final (r, x) in [
      ('/fix', null),
      ('/fix/add', null),
      ('/fix/note', null),
      ('/fix/place', const Spot(at: (77.2167, 28.6315), name: 'A shop', kind: 'shop')),
    ]) {
      await pumpApp(t, route: r, extra: x, size: const Size(320, 568), words: 1.6, overrides: [net().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
