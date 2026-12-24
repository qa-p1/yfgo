// Measures how quickly pieces of the map come from our world files on GitHub and from OpenFreeMap, with the same code that
// the app runs. By hand in `.github/workflows/far.yml`, or: flutter test tool/speed_far.dart
// Writes build/far/numbers.md, and some pieces of OpenFreeMap for the tests of rust/core/src/omt.rs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/sources.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/online.dart';
import 'package:yfgo/world/tile_at.dart';

import '../test/app.dart' show coreLibrary;

const Map<String, Point> cities = {
  'Delhi': (77.2167, 28.6315),
  'Berlin': (13.4050, 52.5200),
  'Tokyo': (139.7006, 35.6896),
  'São Paulo': (-46.6333, -23.5505),
  'Nairobi': (36.8219, -1.2864),
};

/// Only our own files, where OpenFreeMap may not be asked.
const onlyOwn = bool.fromEnvironment('OWN');
const release = String.fromEnvironment('WORLD', defaultValue: 'world-202612');

/// The world files of a release that has no `world.json` yet.
Future<FarSet> _map(YfClient c) async {
  final at = 'https://github.com/qa-p1/yfgo/releases/download/$release';
  final a = await c.get(Uri.parse('$at/plan.json'), why: Why.map);
  final plan = a.json! as Map, m = plan['map'] as Map;
  return FarSet(
    part: plan['part'] as int,
    size: m['size'] as int,
    id: '${m['id']}',
    parts: [for (var i = 0; i < (m['parts'] as int); i++) Uri.parse('$at/map.${'$i'.padLeft(3, '0')}')],
  );
}

int _at(List<int> l, double part) => l.isEmpty ? -1 : l[math.min(l.length - 1, (l.length * part).floor())];

void main() {
  test('how quickly pieces come', () async {
    HttpOverrides.global = null; // the real network
    await Core.open(library: coreLibrary);
    Sources.read(await File('assets/sources.json').readAsString());
    Folder.root = await Directory.systemTemp.createTemp('yfgo');
    final out = Directory('build/far')..createSync(recursive: true);
    final client = YfClient(offline: () => false);
    final set = await _map(client);
    final planet = FarPlanet.open(client, set);
    final own = OwnPieces(() => planet), free = OpenPieces(client);
    final never = Completer<void>().future;
    final lines = [
      '| From | City | Pieces | First view, ms | Median, ms | 95 of 100, ms | Failed |',
      '|---|---|--:|--:|--:|--:|--:|',
    ];
    for (final PieceSource s in [own, if (!onlyOwn) free]) {
      final whole = <int>[];
      for (final c in cities.entries) {
        final (x, y) = tileOf(c.value, 14);
        final times = <int>[];
        var bad = 0;
        Future<void> one(int i, int j) async {
          final w = Stopwatch()..start();
          try {
            await s.piece(14, x + i, y + j, never);
            times.add(w.elapsedMilliseconds);
          } on Object catch (e) {
            if (bad++ == 0) print('>> ${s.name} ${c.key}: $e');
          }
        }

        // What a phone asks for when it opens at a new place: 8 pieces at once, cold.
        final first = Stopwatch()..start();
        await Future.wait([
          for (var i = 0; i < 2; i++)
            for (var j = 0; j < 4; j++) one(i, j),
        ]);
        final view = first.elapsedMilliseconds;
        // Then 32 more while the map is pulled along, four at a time.
        for (var i = 2; i < 10; i++) {
          await Future.wait([for (var j = 0; j < 4; j++) one(i, j)]);
        }
        times.sort();
        whole.addAll(times);
        lines.add(
          '| ${s.name} | ${c.key} | ${times.length} | $view | ${_at(times, 0.5)} | ${_at(times, 0.95)} | $bad |',
        );
        print('>> ${lines.last}');
      }
      whole.sort();
      lines.add('| **${s.name}** | all | ${whole.length} | | **${_at(whole, 0.5)}** | **${_at(whole, 0.95)}** | |');
      print('>> ${lines.last}');
    }
    File('${out.path}/numbers.md').writeAsStringSync('${lines.join('\n')}\n');
    if (onlyOwn) return;
    // Pieces for the tests, as they came.
    try {
      final about = await client.get(OpenPieces.about, why: Why.map);
      File('${out.path}/openfreemap.json').writeAsBytesSync(about.bytes);
      final address = '${((jsonDecode(about.text) as Map)['tiles'] as List).first}';
      for (final (name, city, z) in const [
        ('delhi', 'Delhi', 14),
        ('berlin', 'Berlin', 14),
        ('delhi', 'Delhi', 10),
        ('delhi', 'Delhi', 5),
      ]) {
        final (x, y) = tileOf(cities[city]!, z);
        final u = address.replaceFirst('{z}', '$z').replaceFirst('{x}', '$x').replaceFirst('{y}', '$y');
        final a = await client.get(Uri.parse(u), why: Why.map);
        print('>> $u ${a.status} ${a.bytes.length}');
        if (a.status == 200) File('${out.path}/$name-$z-$x-$y.pbf').writeAsBytesSync(gzip.encode(a.bytes));
      }
    } on Object catch (e) {
      print('>> no pieces to keep: $e');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
