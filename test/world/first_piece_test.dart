import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
