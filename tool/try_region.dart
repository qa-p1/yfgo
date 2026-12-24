// Makes a region from the real world files, to see that it works and how long it takes. By hand:
//   flutter test --dart-define=AT=77.2167,28.6315 --dart-define=KM=5 --dart-define=TO=/tmp/region tool/try_region.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/area.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/sources.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/maker.dart';
import 'package:yfgo/world/regions.dart';

import '../test/app.dart' show coreLibrary;

const at = String.fromEnvironment('AT', defaultValue: '77.2167,28.6315');
const km = String.fromEnvironment('KM', defaultValue: '5');
const to = String.fromEnvironment('TO', defaultValue: '/tmp/yfgo-region');
const only = String.fromEnvironment('PARTS', defaultValue: 'map,places,routes');

void main() {
  test('a real region', () async {
    HttpOverrides.global = null;
    await Core.open(library: coreLibrary);
    Sources.read(await File('assets/sources.json').readAsString());
    Folder.root = Directory('$to/app');
    final client = YfClient(offline: () => false);
    final a = await client.get(worldAddress, why: Why.offline);
    final world = a.status == 200 ? readWorldList(a.text) : await _begun(client);
    final planet = FarPlanet.open(client, world.map), w = Stopwatch()..start();
    final p = at.split(',').map(double.parse).toList();
    final shape = YfShape.circle(lon: p[0], lat: p[1], metres: double.parse(km) * 1000);
    print('>> size ${await mapBytes(await planet, shape, 15)} in ${w.elapsedMilliseconds} ms');
    final wide = YfShape.circle(lon: p[0], lat: p[1], metres: double.parse(km) * 1000 + 10000);
    print('>> with 10 km around it ${await mapBytes(await planet, wide, 15)}');
    w.reset();
    print('>> again in ${w.elapsedMicroseconds} us for ${await mapBytes(await planet, shape, 15)}');
    var last = (Part.map, 0, 0);
    final m = RegionMaker(
      client: client,
      world: world,
      planet: () => planet,
      wish: Wish(
        id: 'try',
        name: 'Try',
        shape: shape.toJson(),
        parts: {for (final n in only.split(',')) Part.values.byName(n)},
        root: Directory(to),
      ),
      tell: (part, done, all) => last = (part, done, all),
    );
    w.reset();
    final r = await m.run(null, (r) async {
      print('>> ${last.$1.name}: ${last.$2} of ${last.$3}, ${w.elapsedMilliseconds} ms, ${r.parts}');
      w.reset();
    });
    print('>> ${r.folder.path} ${r.size}');
  }, timeout: const Timeout(Duration(minutes: 20)));
}

/// The world files of this month before `world.json` is written: without places.
Future<WorldList> _begun(YfClient c) async {
  const base = 'https://github.com/qa-p1/yfgo/releases/download/world-202612', part = 1900000000;
  final plan = (await c.get(Uri.parse('$base/plan.json'), why: Why.offline)).json! as Map, m = plan['map'] as Map;
  List<Uri> parts(String n, int many) => [for (var i = 0; i < many; i++) Uri.parse('$base/$n.${'$i'.padLeft(3, '0')}')];
  final n = m['parts'] as int, list = await c.get(Uri.parse('$base/routes.list'), why: Why.offline);
  final size = ((list.json! as Map)['size'] as num).toInt();
  return WorldList(
    made: DateTime.utc(2026, 12, 24),
    map: FarSet(
      part: part,
      size: m['size'] as int,
      parts: parts('map', n),
      sums: parts('map.sums', n),
      id: '${m['id']}',
    ),
    routes: FarSet(
      part: part,
      size: size,
      parts: parts('routes', (size / part).ceil()),
      list: Uri.parse('$base/routes.list'),
    ),
  );
}
