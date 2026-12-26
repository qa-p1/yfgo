import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/tiles.dart';
import 'package:yfgo/core/errors.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/tiles.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/online.dart';
import 'package:yfgo/world/tile_at.dart';

import '../app.dart' show coreLibrary, delhi;
import '../net.dart';

/// A far file in parts, on a server that leads each part to a signed address, as GitHub does.
class FarServer {
  FarServer(this.bytes, {this.part = 1000000, this.expires = 1800});
  final Uint8List bytes;
  final int part, expires;
  int signed = 0;
  bool refuse = false;

  late final FarSet set = FarSet(
    part: part,
    size: bytes.length,
    id: 'one',
    parts: [for (var i = 0; i * part < bytes.length; i++) Uri.parse('https://github.com/far/map.00$i')],
  );

  Map<String, Object> get answers => {
    'github.com/far/': (FakeAsk a) {
      signed++;
      return (
        302,
        <int>[],
        {
          'location':
              'https://objects.githubusercontent.com/${a.uri.pathSegments.last}?X-Amz-Expires=$expires&n=$signed',
        },
      );
    },
    'objects.githubusercontent.com/': (FakeAsk a) {
      if (refuse) {
        refuse = false;
        return 403;
      }
      final n = int.parse(a.uri.path.split('.').last), from = n * part;
      final b = Uint8List.sublistView(bytes, from, from + part > bytes.length ? bytes.length : from + part);
      final r = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(a.headers['range']!)!;
      return (206, b.sublist(int.parse(r[1]!), int.parse(r[2]!) + 1), const <String, String>{});
    },
  };
}

final never = Completer<void>().future;

class Slow implements PieceSource {
  Slow(this.name, this.wait, {this.fails = false, this.empty = false, this.sure = true});
  bool empty;
  @override
  final bool sure;
  @override
  final String name;
  Duration wait;
  bool fails;
  int asked = 0;
  bool stopped = false;
  @override
  Future<Uint8List?> piece(int z, int x, int y, Future<void> cancelled) async {
    asked++;
    unawaited(cancelled.then((_) => stopped = true));
    await Future<void>.delayed(wait);
    if (fails) throw const AppFailure('net', '');
    if (empty) return null;
    return Uint8List.fromList(utf8.encode(name));
  }
}

void main() {
  late Directory home;
  setUpAll(() => Core.open(library: coreLibrary));
  setUp(() async {
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    FarFile.forget();
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('a range over two parts, and neighbours in one request', () async {
    final all = Uint8List.fromList([for (var i = 0; i < 3500; i++) i & 255]);
    final s = FarServer(all, part: 1000), net = FakeNet(s.answers), f = FarFile(net.client(home), s.set);
    expect(await f.read(900, 2100), all.sublist(900, 2100));
    expect(net.asked.where((a) => a.uri.host == 'github.com').length, 3);
    net.asked.clear();
    final l = await Future.wait([f.read(10, 20), f.read(40, 90), f.read(20, 41)]);
    expect(l, [all.sublist(10, 20), all.sublist(40, 90), all.sublist(20, 41)]);
    expect(net.asked.length, 1, reason: 'one request for all three, and the signed address is known');
    expect(net.asked.single.headers['range'], 'bytes=10-89');
  });

  test('a signed address that ran out is asked for again', () async {
    final all = Uint8List.fromList(List.filled(2000, 7));
    final s = FarServer(all), net = FakeNet(s.answers), f = FarFile(net.client(home), s.set);
    await f.read(0, 10);
    s.refuse = true;
    expect((await f.read(5, 9)).length, 4);
    expect(s.signed, 2);
    expect(FarFile.holds(Uri.parse('https://x.y/?X-Amz-Expires=300')), 240);
    expect(FarFile.holds(Uri.parse('https://x.y/')), 240);
    final later = DateTime.now().toUtc().add(const Duration(minutes: 10)).toIso8601String();
    expect(FarFile.holds(Uri.parse('https://x.y/?se=$later')), inInclusiveRange(530, 545));
  });

  test('a piece of the far map is the same as the piece of the file, and the directories stay', () async {
    final file = File('test/region/delhi/map.pmtiles');
    final s = FarServer(await file.readAsBytes()), net = FakeNet(s.answers);
    final own = await YfTiles.open(files: [file.path]);
    final far = await FarPlanet.open(net.client(home), s.set);
    final (x, y) = tileOf(delhi, 15);
    final l = await Future.wait([for (var i = -1; i < 2; i++) far.piece(15, x + i, y)]);
    for (var i = -1; i < 2; i++) {
      expect(l[i + 1], await own.get_(z: 15, x: x + i, y: y));
    }
    await far.save();
    net.asked.clear();
    final again = await FarPlanet.open(net.client(home), s.set);
    expect(await again.piece(15, x, y), isNotNull);
    expect(net.asked.length, 1, reason: 'only the piece itself');
    expect(await again.piece(3, 0, 0), isNull);
  });

  test('the quicker source is asked first, and the other one when the first takes long', () async {
    final a = Slow('a', const Duration(milliseconds: 900)), b = Slow('b', const Duration(milliseconds: 5));
    final o = OnlinePieces(sources: [a, b], cache: Future.value());
    final first = await o.piece(3, 0, 0, never);
    expect(utf8.decode((first as Piece).bytes), 'b', reason: 'a was slow, so b was asked too');
    for (var i = 0; i < 4; i++) {
      await o.piece(4, i, 0, never);
    }
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(o.order.first, b);
    a.asked = 0;
    await o.piece(5, 0, 0, never);
    expect(a.asked, 0);
    b.fails = true;
    a.wait = const Duration(milliseconds: 1);
    expect(utf8.decode((await o.piece(5, 1, 0, never) as Piece).bytes), 'a');
    o.close();
  });

  test('what was seen is kept, also that there is nothing', () async {
    final a = Slow('a', Duration.zero);
    final c = await YfCache.open(file: '${home.path}/pieces', most: 1 << 20);
    final o = OnlinePieces(sources: [a], cache: Future.value(c));
    await o.piece(3, 1, 1, never);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(utf8.decode((await o.piece(3, 1, 1, never) as Piece).bytes), 'a');
    expect(a.asked, 1);
    o.close();
  });

  test('a server that never answers is soon the second one', () async {
    final a = Slow('a', const Duration(minutes: 1)), b = Slow('b', const Duration(milliseconds: 5));
    final o = OnlinePieces(sources: [a, b], cache: Future.value());
    final clock = Stopwatch()..start();
    await Future.wait([for (var i = 0; i < 6; i++) o.piece(6, i, 0, never)]);
    expect(clock.elapsedMilliseconds, lessThan(1200));
    a.asked = 0;
    clock.reset();
    await Future.wait([for (var i = 0; i < 6; i++) o.piece(7, i, 0, never)]);
    expect(clock.elapsedMilliseconds, lessThan(200));
    expect(a.asked, 0);
    o.close();
  });

  test('"nothing there" is believed only from who knows it, and not kept from others', () async {
    final a = Slow('a', Duration.zero, empty: true, sure: false), b = Slow('b', Duration.zero);
    final c = await YfCache.open(file: '${home.path}/pieces', most: 1 << 20);
    final o = OnlinePieces(sources: [a, b], cache: Future.value(c));
    expect(utf8.decode((await o.piece(3, 1, 1, never) as Piece).bytes), 'b');
    b.fails = true;
    expect(await o.piece(3, 2, 1, never), isA<NoPiece>());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await c.get_(z: 3, x: 2, y: 1), isNull, reason: 'the next look asks again');
    b
      ..fails = false
      ..empty = true;
    expect(await o.piece(3, 2, 1, never), isA<NoPiece>());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await c.get_(z: 3, x: 2, y: 1))?.bytes, isEmpty);
    o.close();
  });

  test(
    'a piece that was asked for is kept, also when the map has moved on, and who comes back waits only for the rest',
    () async {
      final a = Slow('a', const Duration(milliseconds: 80)), off = Completer<void>();
      final c = await YfCache.open(file: '${home.path}/pieces', most: 1 << 20);
      final o = OnlinePieces(sources: [a], cache: Future.value(c));
      final one = o.piece(3, 1, 1, off.future);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      off.complete();
      await expectLater(one, throwsA(isA<AppFailure>()));
      expect(await o.piece(3, 1, 1, never), isA<Piece>());
      expect(a.asked, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await c.get_(z: 3, x: 1, y: 1), isNotNull);
      o.close();
    },
  );

  test('OpenFreeMap: the address from last time is used at once, and one that is gone is asked for again', () async {
    var version = 'b', about = 0;
    final pieces = <String>[];
    final net = FakeNet({
      'tiles.openfreemap.org/planet': (FakeAsk a) {
        about++;
        return jsonEncode({
          'tiles': ['https://tiles.openfreemap.org/map/$version/{z}/{x}/{y}.pbf'],
        });
      },
      'tiles.openfreemap.org/map/': (FakeAsk a) {
        pieces.add(a.uri.path);
        return a.uri.path.startsWith('/map/$version/') ? 204 : 404;
      },
    });
    await Folder.write(Folder.file('world/open'), utf8.encode('https://tiles.openfreemap.org/map/a/{z}/{x}/{y}.pbf'));
    final o = OpenPieces(net.client(home));
    await expectLater(o.piece(3, 1, 1, never), throwsA(isA<AppFailure>()));
    expect(pieces.single, '/map/a/3/1/1.pbf', reason: 'nobody waits for the address');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await o.piece(3, 1, 1, never), isNull);
    expect(pieces.last, '/map/b/3/1/1.pbf');
    expect(about, inInclusiveRange(1, 2), reason: 'twice when the old one failed before the newest was there');
    expect(await Folder.file('world/open').readAsString(), contains('/map/b/'));
  });

  test('many who ask for the same piece are one request, and it stops when all have gone', () async {
    final a = Slow('a', const Duration(milliseconds: 80)), stop = Completer<void>();
    final o = OnlinePieces(sources: [a], cache: Future.value());
    final one = o.piece(3, 1, 1, stop.future), two = o.piece(3, 1, 1, never);
    stop.complete();
    await expectLater(one, throwsA(isA<AppFailure>()));
    expect(await two, isA<Piece>());
    expect((a.asked, a.stopped), (1, false));
    final off = Completer<void>(), three = o.piece(3, 2, 1, off.future);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    off.complete();
    await expectLater(three, throwsA(isA<AppFailure>()));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(a.stopped, isTrue);
    o.close();
  });

  test('slow is: the middle of 20 pieces over 700 ms, or half of them fail', () async {
    final a = Slow('a', const Duration(milliseconds: 750));
    final o = OnlinePieces(sources: [a], cache: Future.value());
    await Future.wait([for (var i = 0; i < 19; i++) o.piece(6, i, 1, never)]);
    expect(o.slow.value, isFalse);
    await o.piece(6, 30, 1, never);
    expect(o.slow.value, isTrue);
    a.wait = Duration.zero;
    for (var i = 0; i < 20; i++) {
      await o.piece(7, i, 1, never);
    }
    expect(o.slow.value, isFalse, reason: 'the connection is good again');
    a.fails = true;
    for (var i = 0; i < 6; i++) {
      await expectLater(o.piece(8, i, 1, never), throwsA(isA<AppFailure>()));
    }
    expect(o.slow.value, isTrue);
    o.close();
  });

  test('a first map that is not whole after three seconds is slow', () async {
    final o = OnlinePieces(sources: [Slow('a', const Duration(milliseconds: 3200))], cache: Future.value());
    final f = o.piece(3, 1, 1, never);
    await Future<void>.delayed(const Duration(milliseconds: 3050));
    expect(o.slow.value, isTrue);
    await f;
    expect(o.firstMap, greaterThan(3000));
    o.close();
  });

  test('the next pieces: deeper in the middle, then around', () {
    final l = nextPieces(const Cam(delhi, 14.4), const Size(390, 844));
    final (x, y) = tileOf(delhi, 15);
    expect(l.first, (15, x, y));
    expect(l.where((p) => p.$1 == 14).length, greaterThan(8));
    expect(l.toSet().length, l.length);
    expect(
      nextPieces(const Cam((179.99, 0), 2), const Size(390, 844)).every((p) => p.$2 >= 0 && p.$2 < 1 << p.$1),
      isTrue,
    );
  });

  test('the client says who was asked', () async {
    final s = FarServer(Uint8List(50)), net = FakeNet(s.answers), c = net.client(home);
    await FarFile(c, s.set).read(0, 5);
    expect(c.asked.value.map((a) => (a.host, a.why)).toSet(), {
      ('github.com', Why.map),
      ('objects.githubusercontent.com', Why.map),
    });
  });

  test('fast-4: the pieces of the next kilometres of a way, from where you are on it', () {
    const line = [(77.20, 28.60), (77.30, 28.60), (77.30, 28.70)];
    final all = piecesOnWay(line, (77.20, 28.60), metres: 5000);
    expect(all.where((t) => t.$1 == 15).length, inInclusiveRange(4, 7));
    expect(all.first, (15, tileOf((77.20, 28.60), 15).$1, tileOf((77.20, 28.60), 15).$2));
    final later = piecesOnWay(line, (77.301, 28.60), metres: 5000);
    expect(later.any((t) => t.$1 == 15 && t.$3 < all.first.$3), isTrue, reason: 'it goes north now');
    expect(later, isNot(contains(all.first)));
    expect(piecesOnWay(const [], (0, 0)), isEmpty);
  });
}
