import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/map/kinds.dart';
import 'package:yfgo/place/wiki.dart';

void main() {
  test('a photo of somebody in the street is none of the burger shop there', () async {
    Kinds.read(File('assets/kinds.json').readAsStringSync());
    const at = (77.22, 28.63);
    const burger = Spot(
      at: at,
      name: 'Burger King Connaught Place',
      kind: 'fast_food',
      area: 'Connaught Place, Delhi',
      source: 'you',
    );
    expect(shows(burger, 'A girl in Connaught Place'), isFalse);
    expect(shows(burger, 'King of the road, Delhi'), isFalse);
    expect(shows(burger, 'Burger King at Connaught Place 2019'), isTrue);
    const garden = Spot(at: at, name: 'Lodhi Garden', kind: 'park', source: 'you');
    expect(shows(garden, 'Squirrel on a wall'), isTrue);
  });
}
