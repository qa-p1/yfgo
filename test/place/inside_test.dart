import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/map/kinds.dart';
import 'package:yfgo/place/inside.dart';
import 'package:yfgo/router.dart';

import '../app.dart';
import '../net.dart';

const _mall = Spot(at: (77.2167, 28.6315), name: 'Test Mall', kind: 'mall');

Map<String, Object?> _way(Map<String, String> tags, [double x = 0]) => {
  'type': 'way',
  'geometry': [
    for (final (a, b) in const [(0.0, 0.0), (0.0002, 0.0), (0.0002, 0.0002), (0.0, 0.0002), (0.0, 0.0)])
      {'lon': 77.2167 + a + x, 'lat': 28.6315 + b},
  ],
  'tags': tags,
};
final _building = {
  'elements': [
    _way({'indoor': 'corridor', 'level': '0;1'}),
    _way({'indoor': 'room', 'shop': 'clothes', 'name': 'Threads', 'level': '1'}, 0.0003),
    _way({'indoor': 'room', 'amenity': 'cafe', 'name': 'Bean', 'level': '0', 'opening_hours': '24/7'}, 0.0006),
    _way({'indoor': 'room', 'name': 'Store room', 'level': '-1'}, 0.0009),
    {
      'type': 'node',
      'lon': 77.2168,
      'lat': 28.6316,
      'tags': {'highway': 'elevator', 'level': '-1-3'},
    },
    {
      'type': 'node',
      'lon': 77.2168,
      'lat': 28.6316,
      'tags': {'amenity': 'bench', 'level': 'x'},
    },
    {'type': 'way', 'tags': 7},
    {'type': 'relation'},
  ],
};

void main() {
  test('floors are read as people write them, and nonsense is not', () {
    expect(floorsOf('0'), [0]);
    expect(floorsOf('1;0'), [0, 1]);
    expect(floorsOf('-2--1'), [-2, -1]);
    expect(floorsOf('-1-2'), [-1, 0, 1, 2]);
    expect(floorsOf('0.5, 2'), [0.5, 2]);
    for (final x in ['', 'x', '5-1', '1-9999', '1e9', 'NaN', 'Infinity', ';;']) {
      expect(floorsOf(x), isEmpty, reason: x);
    }
  });

  testWidgets('map-6: the floors of a mall, its shops, and a search over all of them', (t) async {
    final net = FakeNet({'overpass.private.coffee': _building});
    final box = await pumpApp(t, size: const Size(390, 2400), overrides: [net.override]);
    box.read(routerProvider).push('/place', extra: _mall);
    await until(t, find.text('Floor by floor'));
    expect(find.text('3 floors, 2 places inside'), findsOneWidget);
    await t.ensureVisible(find.text('Floor by floor'));
    await settle(t);
    await t.tap(find.text('Floor by floor'));
    await until(t, find.text('Ground floor'));
    await until(t, find.text('Bean'));
    expect(find.text('Threads'), findsNothing);
    expect(find.textContaining('Open'), findsWidgets);
    await t.tap(find.text('1'));
    await until(t, find.text('Threads'));
    expect(find.text('Bean'), findsNothing);
    await t.enterText(find.byType(EditableText).last, 'be');
    await until(t, find.text('Bean'));
    expect(find.textContaining('Ground floor'), findsWidgets);
    expect(net.asked.where((x) => x.uri.host.contains('overpass')), hasLength(1));
  });

  testWidgets('without a plan nothing is offered, and the page says so', (t) async {
    final net = FakeNet({
      'overpass.private.coffee': {'elements': <Object>[]},
    });
    final box = await pumpApp(t, overrides: [net.override]);
    box
        .read(routerProvider)
        .push(
          '/inside',
          extra: const Spot(at: (77.3, 28.5), name: 'Other', kind: 'mall'),
        );
    await settle(t);
    await until(t, find.text('Nobody has drawn this building from inside yet.'));
  });

  test('a busy building of the world is read', () {
    final i = insideOf(_building, kindOf: (x) => Kinds.ofOsm(x)?.id ?? '');
    expect(i.floors, [-1, 0, 1]);
    expect(i.first, 0);
    expect(i.on(1).map((r) => r.kind), containsAll([RoomKind.corridor, RoomKind.room, RoomKind.lift]));
    expect(insideOf(null, kindOf: (_) => '').empty, isTrue);
  });
}
