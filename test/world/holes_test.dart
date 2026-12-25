import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/sources.dart';
import 'package:yfgo/map/tiles.dart';

import '../net.dart';

void main() {
  test('a piece of the map that failed is tried again until it is there, or nobody looks any more', () async {
    MapTiles.waits = const [0];
    addTearDown(() => MapTiles.waits = const [1, 2, 3, 5, 8, 12, 20, 30]);
    var asked = 0;
    MapTiles.give('map', (z, x, y, cancelled) async {
      asked++;
      return asked < 5 ? const LaterPiece() : Piece(Uint8List(3));
    });
    final gone = Completer<void>();
    final a = await MapTiles.answer('map', 3, 2, 1, gone.future);
    expect(a, isA<Piece>());
    expect(asked, 5);

    MapTiles.waits = const [600];
    asked = -1000;
    final waiting = MapTiles.answer('map', 3, 2, 1, gone.future);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, -999);
    MapTiles.wake();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, -998, reason: 'a better connection does not wait for the clock');
    gone.complete();
    expect(await waiting, isA<LaterPiece>());
  });

  test('the map does not stand behind large files', () async {
    Sources.read('[{"name":"files","hosts":["files.org"],"atOnce":6}]');
    addTearDown(() => Sources.all = const []);
    final net = FakeNet({'files.org/': 'x'})..wait = const Duration(milliseconds: 40);
    final c = YfClient(offline: () => false, make: net.http);
    addTearDown(c.close);
    final order = <String>[];
    Future<void> get(String n, Why why) => c.get(Uri.parse('https://files.org/$n'), why: why).then((_) => order.add(n));
    final all = [for (var i = 0; i < 9; i++) get('large$i', Why.offline)];
    await Future<void>.delayed(const Duration(milliseconds: 5));
    all.add(get('map', Why.map));
    await Future.wait(all);
    expect(order.indexOf('map'), lessThan(4));
    expect(order, hasLength(10));
  });
}
