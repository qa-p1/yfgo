import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/tiles.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/map/tiles.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/online.dart';
import 'package:yfgo/world/tile_at.dart';

import '../app.dart' show coreLibrary, delhi;
import '../net.dart';
import 'little_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;
  setUpAll(() => Core.open(library: coreLibrary));
  setUp(() async {
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    FarFile.forget();
    rootBundle.clear();
  });
  tearDown(() => home.deleteSync(recursive: true));

  /// Asks for the piece of a place as the map does at its start. The list of the world files from last time is on the device, and
  /// the newest one is on its way for so long.
  Future<(PieceAnswer, int)> first(Object Function(String list) newest) async {
    final world = littleWorld(made: '2026-12-26'), json = world.keys.firstWhere((k) => k.endsWith('world.json'));
    final text = world[json]! as String;
    await Folder.write(Folder.file('world/list.json'), utf8.encode(text));
    world[json] = (FakeAsk a) => newest(text);
    world['tiles.openfreemap.org/'] = 500;
    final net = FakeNet(world);
    final box = ProviderContainer(overrides: [net.override]);
    addTearDown(box.dispose);
    final (x, y) = tileOf(delhi, 15);
    final clock = Stopwatch()..start();
    final a = await box
        .read(onlinePiecesProvider)
        .piece(15, x, y, Completer<void>().future)
        .timeout(const Duration(seconds: 6));
    return (a, clock.elapsedMilliseconds);
  }

  Future<String> after(int ms, String text) => Future.delayed(Duration(milliseconds: ms), () => text);

  // It once did: the first look at a new city stayed empty until the map was moved again.
  test('the first piece comes when the list of the world files arrives while it is waited for', () async {
    for (final ms in const [0, 5, 20, 60, 200]) {
      expect((await first((t) => after(ms, t))).$1, isA<Piece>(), reason: 'after $ms ms');
      FarFile.forget();
    }
  });

  test('nobody who looks at the map waits for the newest list, and a server without it is no harm', () async {
    final (a, ms) = await first((t) => after(4000, t));
    expect(a, isA<Piece>());
    expect(ms, lessThan(1500));
    FarFile.forget();
    expect((await first((t) => 500)).$1, isA<Piece>());
  });

  test('a list that is too old to be true is not used when the newest can be had', () async {
    Clock.now = () => DateTime.utc(2027, 6);
    addTearDown(() => Clock.now = DateTime.now);
    await Folder.write(
      Folder.file('world/list.json'),
      utf8.encode(littleWorld(made: '2027-01-24').values.first as String),
    );
    final net = FakeNet(littleWorld(id: '20270524', made: '2027-05-24'));
    final box = ProviderContainer(overrides: [net.override]);
    addTearDown(box.dispose);
    expect((await box.read(worldNowProvider).list()).map.id, '20270524');
  });

  test('what the app brings along about the planet map is of the list that it brings along', () async {
    final list = readWorldList(await rootBundle.loadString('assets/world.json')).map;
    final start = FarStart.read(await rootBundle.load('assets/world.start'));
    expect(start.id, list.id);
    expect(start.parts.length, greaterThan(2900));
    expect(start.parts.values.every((n) => n < list.parts.length), isTrue);
    final p = await YfPlanet.load(id: list.id, saved: start.known);
    // Land from far needs nobody, a street needs one directory, and it is known where its pieces are.
    expect((await p.piece(z: 8, x: 75, y: 96)).done, isTrue);
    final far = await p.piece(z: 15, x: 9649, y: 12315);
    expect(far.need.length, 1);
    expect(start.parts[far.need.single.from], inInclusiveRange(0, 73));
  });

  test('while a directory comes, the way to the pieces in it is looked up', () async {
    final asked = <String>[];
    final net = FakeNet({
      'github.com/far/': (FakeAsk a) async {
        asked.add(a.uri.path);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return (302, <int>[], {'location': 'https://objects.githubusercontent.com/x?X-Amz-Expires=1800'});
      },
      'objects.githubusercontent.com/': 500,
    });
    final list = readWorldList(await rootBundle.loadString('assets/world.json')).map;
    final set = FarSet(
      part: list.part,
      size: list.size,
      id: list.id,
      parts: [for (var i = 0; i < list.parts.length; i++) Uri.parse('https://github.com/far/$i')],
    );
    final start = FarStart.read(await rootBundle.load('assets/world.start'));
    final p = await FarPlanet.open(net.client(home), set, start: start);
    await expectLater(p.piece(15, 9649, 12315), throwsA(anything));
    expect(asked.take(2).toSet(), {
      '/far/73',
      '/far/${start.parts[(await p.planet.piece(z: 15, x: 9649, y: 12315)).need.single.from]}',
    });
  });
}
