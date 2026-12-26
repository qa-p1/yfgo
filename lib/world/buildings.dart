import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/sky.dart';
import '../core/point.dart';
import '../map/tiles.dart';
import 'tile_at.dart';

/// Buildings stand in the pieces of this zoom.
const buildingsZoom = 15;

/// The pieces of a zoom in a box, the ones nearest to its middle first, at most [most].
List<(int, int)> piecesIn((double, double, double, double) box, int z, {int most = 30}) {
  final (w, s, e, n) = box;
  final side = 1 << z;
  final (x0, y0) = tileOf((w, n), z);
  var (x1, y1) = tileOf((e, s), z);
  if (x1 < x0) x1 += side; // over the line of 180 degrees
  final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, r = math.sqrt(most).ceil();
  final l = [
    for (var x = math.max(x0, (cx - r).floor()); x <= math.min(x1, (cx + r).ceil()); x++)
      for (var y = math.max(y0, (cy - r).floor()); y <= math.min(y1, (cy + r).ceil()); y++) (x, y),
  ];
  num far((int, int) t) => (t.$1 - cx) * (t.$1 - cx) + (t.$2 - cy) * (t.$2 - cy);
  l.sort((a, b) => far(a).compareTo(far(b)));
  return [for (final (x, y) in l.take(most)) (x % side, y)];
}

/// The pieces of the map with their bytes, from the regions or from the internet.
Future<List<YfPieceAt>> bringPieces(List<(int, int)> which, int z) async => [
  for (final (i, a) in (await Future.wait([for (final (x, y) in which) MapTiles.ask('map', z, x, y)])).indexed)
    if (a is Piece) YfPieceAt(z: z, x: which[i].$1, y: which[i].$2, bytes: a.bytes),
];

/// The piece with the streets and houses at a point, when it is there soon.
Future<YfPieceAt?> pieceAt(Point at) async {
  final l = await bringPieces([
    tileOf(at, buildingsZoom),
  ], buildingsZoom).timeout(const Duration(seconds: 6), onTimeout: () => const []);
  return l.firstOrNull;
}

/// The buildings in a box, for their shade.
Future<YfBuildings?> buildingsIn((double, double, double, double) box, {int most = 30}) async {
  final l = await bringPieces(piecesIn(box, buildingsZoom, most: most), buildingsZoom);
  return l.isEmpty ? null : YfBuildings.fromPieces(pieces: l);
}

/// The buildings around a point.
final buildingsNearProvider = FutureProvider.autoDispose.family<YfBuildings?, Point>((ref, at) {
  final (x, y) = tileOf(at, buildingsZoom);
  final a = middleOf(buildingsZoom, x - 1, y + 1), b = middleOf(buildingsZoom, x + 1, y - 1);
  return buildingsIn((a.$1, a.$2, b.$1, b.$2), most: 9);
});
