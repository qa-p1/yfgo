import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' hide Finder;
import 'package:yfgo/core/bridge/api/area.dart';
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/bridge/api/tiles.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/line.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/search/finder.dart';
import 'package:yfgo/world/address.dart';
import 'package:yfgo/world/area_online.dart';
import 'package:yfgo/world/download.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/night.dart';
import 'package:yfgo/world/pieces.dart';
import 'package:yfgo/world/regions.dart';
import 'package:yfgo/world/tile_at.dart';

import '../app.dart' show coreLibrary, delhi;
import '../net.dart';
import 'little_world.dart';

void main() {
  late Directory home;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    await Core.open(library: coreLibrary);
  });
  setUp(() async {
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    FarFile.forget();
    await Settings.open();
    await Regions.open();
  });
  tearDown(() => home.deleteSync(recursive: true));

  ProviderContainer box(FakeNet net) {
    final b = ProviderContainer(
      retry: (_, _) => null,
      overrides: [net.override, lineProvider.overrideWith(FreeLine.new)],
    );
    addTearDown(b.dispose);
    b.listen(downloadsProvider, (_, _) {});
    return b;
  }

  Wish wish({
    String id = 'one',
    Set<Part> parts = const {Part.map, Part.places, Part.routes},
    double metres = 900,
    bool auto = false,
  }) => Wish(
    id: id,
    name: 'Connaught Place',
    shape: YfShape.circle(lon: delhi.$1, lat: delhi.$2, metres: metres).toJson(),
    parts: parts,
    root: Folder.folder('regions'),
    auto: auto,
  );

  test('a region with its map, places and streets, which work together', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    final seen = <Part>[];
    b.listen(downloadsProvider, (_, l) {
      final p = l.firstOrNull?.part;
      if (p != null && !seen.contains(p)) seen.add(p);
    });
    await b.read(downloadsProvider.notifier).start(wish());
    await ended(b);
    expect(seen, [Part.map, Part.places, Part.routes]);
    final r = b.read(regionsProvider).single;
    expect(r.parts.keys.toSet(), {Part.map, Part.places, Part.routes, Part.limits});
    expect(r.made, DateTime.utc(2026, 12, 24).millisecondsSinceEpoch ~/ 1000);
    for (final p in r.parts.keys) {
      expect(await File(r.file(p)).length(), r.parts[p]);
    }
    final e = await b.read(engineProvider.future);
    final (x, y) = tileOf(delhi, 15);
    expect(await e.tiles!.get_(z: 15, x: x, y: y), isNotNull);
    expect(e.covers(delhi), isTrue);
    final l = await e.index!.near(
      lon: delhi.$1,
      lat: delhi.$2,
      only: const YfFilter(flags: [], open: false, kinds: ['cafe']),
      within: 900,
      most: 5,
      when: 0,
    );
    expect(l, isNotEmpty);
    expect(e.roads, isNotNull);
    expect(r.folder.listSync().map((f) => f.path.split('/').last).toSet(), {
      'region.json', 'map.pmtiles', 'places.yfs', 'routes.rd5s', 'limits.yfl', //
    });
  });

  test('stopped at any moment it goes on where it was', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    var asked = 0;
    net.wait = const Duration(milliseconds: 15);
    await b.read(downloadsProvider.notifier).start(wish());
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration(milliseconds: 40 + i * 17));
      b.read(downloadsProvider.notifier).pause('one');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (b.read(downloadsProvider).isEmpty) break;
      expect(b.read(downloadsProvider).single.stage, LoadStage.paused);
      asked = net.asked.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(net.asked.length - asked, lessThanOrEqualTo(2), reason: 'only what was on its way');
      asked = net.asked.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(net.asked.length, asked, reason: 'nothing is asked while it rests');
      b.read(downloadsProvider.notifier).goOn('one');
    }
    net.wait = Duration.zero;
    await ended(b);
    final r = b.read(regionsProvider).single;
    await yfCheckMap(file: r.file(Part.map), stop: YfStop());
    await yfCheckIndex(file: r.file(Part.places));
    // No range of pieces came twice.
    final ranges = [
      for (final a in net.asked)
        if (a.uri.host.startsWith('objects') && a.uri.path.contains('map.0') && a.headers['range'] != null)
          '${a.uri.path}${a.headers['range']}',
    ];
    expect(ranges.length - ranges.toSet().length, lessThanOrEqualTo(12), reason: 'at most the ones that were cut');
  });

  test('a closed app finds its download again, and a lost network ends with a calm wait', () async {
    await wish().save(); // as it lies there after the app was killed
    final net = FakeNet(littleWorld())..dead = true, b = box(net);
    b.read(downloadsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(b.read(downloadsProvider).single.stage, LoadStage.line);
    expect(b.read(downloadsProvider).single.why!.code, 'net');
    net.dead = false;
    await ended(b); // by itself, after some seconds
    expect(b.read(regionsProvider).single.id, 'one');
  });

  test('a month later only the pieces that changed are loaded', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    await b.read(downloadsProvider.notifier).start(wish(parts: const {Part.map}));
    await ended(b);
    final first = b.read(regionsProvider).single;
    final before = await File(first.file(Part.map)).readAsBytes();
    // The same pieces in a planet file with another name.
    net.answers
      ..clear()
      ..addAll(littleWorld(id: '20270124', made: '2027-01-24'));
    Directory('${home.path}/kept').deleteSync(recursive: true); // a day later
    b.invalidate(worldListProvider);
    net.asked.clear();
    await b.read(downloadsProvider.notifier).start(wish(parts: const {Part.map}));
    await ended(b);
    final second = b.read(regionsProvider).single;
    expect(second.versions[Part.map], '20270124');
    expect(
      second.file(Part.map),
      isNot(first.file(Part.map)),
      reason: 'the old file was in use until the new one was whole',
    );
    expect(File(first.file(Part.map)).existsSync(), isFalse);
    var bytes = 0;
    for (final a in net.asked) {
      final r = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(a.headers['range'] ?? '');
      if (r != null) bytes += int.parse(r[2]!) - int.parse(r[1]!) + 1;
    }
    expect(bytes, lessThan(before.length ~/ 5), reason: 'only directories and checksums');
    final (x, y) = tileOf(delhi, 15);
    final t = await YfTiles.open(files: [second.file(Part.map)]);
    expect(await t.get_(z: 15, x: x, y: y), isNotNull);
  });

  test('regions over each other keep shared pieces once, and survive when one goes', () async {
    final net = FakeNet(littleWorld()), b = box(net), d = b.read(downloadsProvider.notifier);
    await d.start(wish(parts: const {Part.map}, metres: 900));
    await ended(b);
    await d.start(wish(id: 'two', parts: const {Part.map}, metres: 1000));
    await ended(b);
    Region of(String id) => b.read(regionsProvider).firstWhere((r) => r.id == id);
    expect(of('two').uses, ['one']);
    expect(of('two').parts[Part.map], lessThan(of('one').parts[Part.map]! ~/ 2));
    await d.remove(of('one'));
    expect(b.read(regionsProvider).length, 1);
    expect(of('two').uses, isEmpty);
    final (x, y) = tileOf(delhi, 15);
    final t = await YfTiles.open(files: [of('two').file(Part.map)]);
    expect(await t.get_(z: 15, x: x, y: y), isNotNull);
    expect(Directory('${home.path}/regions/one').existsSync(), isFalse);
  });

  test('what a person asks for goes before what yfgo loads by itself', () async {
    final net = FakeNet(littleWorld())..wait = const Duration(milliseconds: 20), b = box(net);
    final d = b.read(downloadsProvider.notifier), done = <String>[];
    b.listen(
      regionsProvider,
      (_, l) => done.addAll([
        for (final r in l)
          if (r.parts.length == 3 && !done.contains(r.id)) r.id,
      ]),
    );
    await d.start(wish(id: 'auto', auto: true));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await d.start(wish(id: 'mine', metres: 400));
    await ended(b);
    expect(done, ['mine', 'auto']);
  });

  test('cancelled, nothing of it is left', () async {
    final net = FakeNet(littleWorld())..wait = const Duration(milliseconds: 30), b = box(net);
    final d = b.read(downloadsProvider.notifier);
    await d.start(wish());
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await d.cancel('one');
    expect(b.read(downloadsProvider), isEmpty);
    expect(Directory('${home.path}/regions/one').existsSync(), isFalse);
  });

  test('without a region, places and streets around a point come from the world files', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    final near = b.read(areaOnlineProvider);
    final i = await near.index(delhi);
    expect(i, isNotNull);
    final l = await i!.near(
      lon: delhi.$1,
      lat: delhi.$2,
      only: const YfFilter(flags: [], open: false, kinds: ['cafe']),
      within: 2000,
      most: 5,
      when: 0,
    );
    expect(l, isNotEmpty);
    net.asked.clear();
    await near.index((delhi.$1 + 0.001, delhi.$2));
    await near.index((delhi.$1 - 0.05, delhi.$2 + 0.02));
    expect(net.asked, isEmpty, reason: 'it is there now, and so is the rest of the town');
    expect(Directory('${home.path}/near').listSync(recursive: true).where((f) => f.path.contains('.part')), isEmpty);
    expect(await near.roads([delhi, (delhi.$1 + 0.004, delhi.$2 + 0.002)]), isTrue);
    final e = await b.read(engineProvider.future);
    expect(e.covers(delhi, Part.routes), isTrue);
    expect(e.roads!.knowsLimits(), isTrue, reason: 'lanes and low bridges come with the ways');
    expect(b.read(regionsProvider), isEmpty, reason: 'nobody saved a region');
  });

  test('of a large city the best known places come first, and the rest only for who searches', () async {
    AreaOnline.first = 100000;
    addTearDown(() => AreaOnline.first = 1 << 20);
    final net = FakeNet(littleWorld(large: true)), b = box(net), near = b.read(areaOnlineProvider);
    const at = (77.1, 28.1);
    int bytes() => net.asked.fold(0, (n, a) {
      final r = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(a.headers['range'] ?? '');
      return r == null ? n : n + int.parse(r[2]!) - int.parse(r[1]!) + 1;
    });
    Future<int> all(YfIndex? i) async => (await i!.near(
      lon: at.$1,
      lat: at.$2,
      only: const YfFilter(flags: [], open: false, kinds: []),
      within: 30000,
      most: 90000,
      when: 0,
    )).length;

    final some = await all(await near.index(at, whole: false));
    expect(some, greaterThan(2000));
    expect(bytes(), inInclusiveRange(100000, 101000));
    expect(b.read(nearAreasProvider).single.id, startsWith('h'));
    net.asked.clear();
    await near.index(at, whole: false);
    expect(net.asked, isEmpty);

    // Now somebody searches: the rest comes, and what is here already does not come twice.
    expect(await all(await near.index(at)), greaterThan(some * 2));
    expect(bytes(), lessThan(393750 - 99000));
    expect(b.read(nearAreasProvider).single.id, startsWith('q'));
    net.asked.clear();
    await near.index(at);
    await near.index(at, whole: false);
    expect(net.asked, isEmpty);
  });

  test('a list in a large city has something in a moment, and all of it after that', () async {
    AreaOnline.first = 100000;
    addTearDown(() => AreaOnline.first = 1 << 20);
    final net = FakeNet(littleWorld(large: true)), b = box(net), near = b.read(areaOnlineProvider);
    const at = (77.1, 28.1), only = YfFilter(flags: [], open: false, kinds: []);
    Future<List<YfNear>> all(YfIndex i) =>
        i.near(lon: at.$1, lat: at.$2, only: only, within: 30000, most: 90000, when: 0);

    // Whoever asks for a whole map is not told that one is here.
    final sizes = <int>[], known = <int>{};
    await for (final i in near.growing(at)) {
      final l = await all(i!);
      expect((await b.read(engineProvider.future)).covers(at), sizes.isNotEmpty);
      if (sizes.isEmpty) known.addAll(l.map((n) => n.place.id));
      sizes.add(l.length);
    }
    expect(sizes, hasLength(2));
    expect(sizes.last, greaterThan(sizes.first * 2));
    // All of it is here now, so there is one answer.
    expect(await near.growing(at).length, 1);

    // A place that few know is found by its number too, on a device that has only the beginning.
    final last = (await all((await near.index(at))!)).firstWhere((n) => !known.contains(n.place.id)).place;
    await near.clear();
    net.asked.clear();
    final first = await near.place(known.first, at);
    expect(first!.id, known.first);
    expect(b.read(nearAreasProvider).single.id, startsWith('h'));
    expect((await near.place(last.id, at))!.name, last.name);
    expect(b.read(nearAreasProvider).single.id, startsWith('q'));
  });

  test('where no map is saved a point still has its street, out of the piece of the map there', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    b.listen(mapPiecesProvider, (_, _) {});
    final areas = b.read(areaOnlineProvider);
    const janpath = (77.2191, 28.62752);
    expect((await (await areas.best(janpath))!.at(lon: janpath.$1, lat: janpath.$2)).street, isEmpty);
    final a = await addressAt(areas, janpath);
    expect((a!.house, a.street), ('77', 'Janpath'));
    expect(a.line, '77 Janpath, New Delhi');
  });

  test('what is typed before the places around are there is found when they come', () async {
    final net = FakeNet(littleWorld())..wait = const Duration(milliseconds: 60), b = box(net);
    final f = Finder(b)..view = (delhi.$1 - 0.01, delhi.$2 - 0.01, delhi.$1 + 0.01, delhi.$2 + 0.01);
    addTearDown(f.dispose);
    final came = f.bringAround();
    await f.type('bakebury');
    expect(f.coming, isTrue);
    expect(f.places, isEmpty);
    await came;
    for (var i = 0; i < 300 && f.places.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(f.coming, isFalse);
    expect(f.places.first.name, 'Cafe Bakeburry');
  });

  test('offline-5: woken at night, it loads what is new and says when it is ready', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    await b.read(downloadsProvider.notifier).start(wish(parts: const {Part.map}));
    await ended(b);
    net.answers
      ..clear()
      ..addAll(littleWorld(id: '20270124', made: '2027-01-24'));
    Directory('${home.path}/kept').deleteSync(recursive: true);
    b.invalidate(worldListProvider);
    expect(await work(container: b, most: const Duration(seconds: 20)), isTrue);
    expect(b.read(regionsProvider).single.versions[Part.map], '20270124');
  });

  test('two engines do not write the same region', () async {
    final net = FakeNet(littleWorld()), b = box(net);
    await Folder.write(Folder.file('world/busy'), [49]);
    await b.read(downloadsProvider.notifier).start(wish());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(net.asked, isEmpty);
    expect(b.read(downloadsProvider).single.stage, LoadStage.waits);
  });

  test('a list from a newer yfgo is said in words', () {
    expect(
      () => readWorldList(jsonEncode({'v': 2, 'sets': {}})),
      throwsA(predicate((Object e) => '$e'.contains('new'))),
    );
    expect(Uint8List(0), isEmpty);
  });
}
