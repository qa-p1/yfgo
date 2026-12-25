import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/view.dart';
import '../core/errors.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import 'regions.dart';

/// Heights of the ground: from the regions, then from Mapterhorn, then from the terrain tiles on AWS.
final heightsProvider = FutureProvider<YfHeights>((ref) {
  final regions = ref.watch(regionsProvider);
  return YfHeights.open(
    files: [
      for (final r in regions)
        if (r.parts.containsKey(Part.heights)) r.file(Part.heights),
    ],
    zoom: 12,
  );
});

/// Where a height picture is on the internet, the best place first.
List<Uri> heightAddresses(int z, int x, int y) => [
  Uri.parse('https://tiles.mapterhorn.com/$z/$x/$y.webp'),
  Uri.parse('https://s3.amazonaws.com/elevation-tiles-prod/terrarium/$z/$x/$y.png'),
];

/// Loads the bytes of a height picture. Null where there is none.
Future<List<int>?> loadHeight(
  YfClient client,
  int z,
  int x,
  int y, {
  Why why = Why.map,
  Future<void>? cancelled,
}) async {
  Object? last;
  for (final u in heightAddresses(z, x, y)) {
    try {
      final a = await client.get(u, why: why, keep: const Duration(days: 90), cancelled: cancelled);
      if (a.status == 200) return a.bytes;
    } on Object catch (e) {
      if (AppFailure.of(e).code == 'stopped') rethrow; // nobody wants it: the next address is not asked either
      last = e;
    }
  }
  if (last != null) throw last;
  return null;
}

/// Metres above the sea at a point. Null when it is not known.
final heightAtProvider = FutureProvider.autoDispose.family<double?, Point>((ref, at) async {
  final h = await ref.watch(heightsProvider.future);
  final own = await h.at(lon: at.$1, lat: at.$2);
  if (own != null) return own;
  try {
    for (final p in await h.missing(line: [at])) {
      final b = await loadHeight(ref.read(clientProvider), p.z, p.x, p.y);
      if (b != null) await h.give(z: p.z, x: p.x, y: p.y, picture: b);
    }
    return await h.at(lon: at.$1, lat: at.$2);
  } on Object catch (e) {
    Log.warn('heights', e);
    return null;
  }
});
