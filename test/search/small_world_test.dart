// The places that come inside the app: a city by its name is the first answer, from wherever one looks.
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/point.dart' show Point;
import 'package:yfgo/core/rust.dart';

import '../app.dart' show coreLibrary;

void main() {
  test('a large city by its name comes first, from near and from far', () async {
    await Core.open(library: coreLibrary);
    final index = await YfIndex.open(files: ['assets/world-small/world.yfs']);
    const cities = [
      'Delhi',
      'Mumbai',
      'Berlin',
      'Paris',
      'London',
      'Tokyo',
      'New York',
      'Nairobi',
      'Cairo',
      'Sydney',
      'Lima',
    ];
    const List<Point> from = [(77.21, 28.61), (13.40, 52.52), (-74.0, 40.71)];
    final wrong = <String>[];
    for (final me in from) {
      for (final city in cities) {
        final a = await index.find(
          ask: YfAsk(
            words: city.toLowerCase(),
            me: me,
            view: YfBounds(west: me.$1 - 1, south: me.$2 - 1, east: me.$1 + 1, north: me.$2 + 1),
            when: 1798086600,
            language: 'en',
            yours: const [],
            only: const YfFilter(flags: [], open: false, kinds: []),
            without: const [],
            pages: const [],
            limit: 400,
            most: 24,
          ),
          stop: YfStop(),
        );
        final p = [?a.lead, ...a.near, ...a.far].firstOrNull?.place;
        final said = '${p?.name} ${p?.names.map((n) => n.$2).join(' ')}'.toLowerCase();
        if (p == null || !said.contains(city.toLowerCase()) || !const {'city', 'capital', 'town'}.contains(p.kind)) {
          wrong.add('$city from $me -> ${p?.name} [${p?.kind}]');
        }
      }
    }
    expect(wrong, isEmpty);
  });
}
