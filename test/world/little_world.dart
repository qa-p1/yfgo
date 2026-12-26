import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yfgo/core/log.dart';
import 'package:yfgo/world/download.dart';
import 'package:yfgo/world/far.dart';

import '../net.dart';

/// A world of 2 by 1.5 km around Connaught Place, on a server like GitHub's: `world.json`, the map in parts of 400,000 bytes with
/// its checksums, one route file, and the places that `rust/world` made (YFGO_KEEP in rust/world/tests/world.rs).
///
/// With [large] its places are twenty thousand in one square, as in a large city.
Map<String, Object> littleWorld({String id = '20261224', String made = '2026-12-24', bool large = false}) {
  const base = 'https://github.com/qa-p1/yfgo/releases/download', part = 400000;
  Uint8List file(String n) => File(n).readAsBytesSync();
  final map = file('rust/core/tests/files/cp.pmtiles'), routes = file('rust/core/tests/files/E75_N25.rd5');
  final places = file(large ? 'test/data/world/large.places' : 'test/data/world/places.000');
  final sets = <String, Uint8List>{};
  void cut(String name, Uint8List b) {
    for (var i = 0; i * part < b.length; i++) {
      final end = (i + 1) * part > b.length ? b.length : (i + 1) * part;
      sets['$name.00$i'] = Uint8List.sublistView(b, i * part, end);
    }
  }

  cut('map', map);
  cut('routes', routes);
  cut('places', places);
  final limits = file('test/data/world/limits.000');
  cut('limits', limits);
  for (var i = 0; i < 5; i++) {
    sets['map.sums.00$i'] = file('test/data/world/map.sums.00$i');
  }
  sets['limits.list'] = file('test/data/world/limits.list');
  sets['places.list'] = file(large ? 'test/data/world/large.list' : 'test/data/world/places.list');
  sets['routes.list'] = utf8.encode(
    jsonEncode({
      'v': 1,
      'size': routes.length,
      'files': [
        ['E75_N25.rd5', 0, routes.length],
      ],
    }),
  );
  final month = 'world-${made.substring(0, 7).replaceAll('-', '')}';
  List<String> parts(String n) => [
    for (final k in sets.keys)
      if (RegExp('^$n\\.\\d+\$').hasMatch(k)) '$base/$month/$k',
  ];
  final list = WorldNow.testList = jsonEncode({
    'v': 1,
    'made': made,
    'sets': {
      'map': {
        'part': part,
        'size': map.length,
        'parts': parts('map'),
        'sums': [for (var i = 0; i < 5; i++) '$base/$month/map.sums.00$i'],
        'id': id,
      },
      'routes': {
        'part': part,
        'size': routes.length,
        'parts': parts('routes'),
        'list': '$base/$month/routes.list',
        'per_km2': 90,
      },
      'places': {
        'part': part,
        'size': places.length,
        'parts': parts('places'),
        'list': '$base/$month/places.list',
        'per_km2': 60,
      },
      'limits': {
        'part': part,
        'size': limits.length,
        'parts': parts('limits'),
        'list': '$base/$month/limits.list',
        'per_km2': 1,
      },
    },
  });
  return {
    'github.com/qa-p1/yfgo/releases/download/world/world.json': list,
    'github.com/qa-p1/yfgo/releases/download/$month/': (FakeAsk a) => (
      302,
      <int>[],
      {'location': 'https://objects.githubusercontent.com/$month/${a.uri.pathSegments.last}?X-Amz-Expires=1800'},
    ),
    // Small lists are asked for whole, and the client follows them by itself.
    'github.com/qa-p1/yfgo/releases/download/$month/places.list': sets['places.list']!,
    'github.com/qa-p1/yfgo/releases/download/$month/limits.list': sets['limits.list']!,
    'github.com/qa-p1/yfgo/releases/download/$month/routes.list': sets['routes.list']!,
    for (final e in sets.entries) 'objects.githubusercontent.com/$month/${e.key}': e.value,
  };
}

/// Waits until no download is left.
Future<void> ended(ProviderContainer b) async {
  for (var i = 0; i < 1500; i++) {
    final l = b.read(downloadsProvider);
    if (l.isEmpty) return;
    if (l.any((l) => l.stage == LoadStage.failed)) throw StateError('failed: ${l.first.why} ${l.first.part}');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  final l = b.read(downloadsProvider).first;
  print('>> ${Log.last.reversed.take(12).join('\n>> ')}');
  throw StateError('not ended: ${l.stage} ${l.part} ${l.done}/${l.all} ${l.why}');
}
