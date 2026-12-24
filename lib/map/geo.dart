import 'dart:math' as math;

import '../core/point.dart';

export '../core/point.dart';

// Small makers of GeoJSON for the overlays.

Map<String, Object?> feature(Map<String, Object?> geometry, [Map<String, Object?> about = const {}]) => {
  'type': 'Feature',
  'properties': about,
  'geometry': geometry,
};
Map<String, Object?> collection(Iterable<Map<String, Object?>> features) => {
  'type': 'FeatureCollection',
  'features': features.toList(),
};
Map<String, Object?> pointAt(Point p, [Map<String, Object?> about = const {}]) => feature({
  'type': 'Point',
  'coordinates': [p.$1, p.$2],
}, about);
Map<String, Object?> lineOf(Iterable<Point> l, [Map<String, Object?> about = const {}]) => feature({
  'type': 'LineString',
  'coordinates': [
    for (final p in l) [p.$1, p.$2],
  ],
}, about);

/// A shape with its holes: the first ring is the edge. Rings are closed when they are not.
Map<String, Object?> shapeOf(Iterable<List<Point>> rings, [Map<String, Object?> about = const {}]) => feature({
  'type': 'Polygon',
  'coordinates': [
    for (final r in rings)
      [
        for (final p in r) [p.$1, p.$2],
        if (r.isNotEmpty && r.first != r.last) [r.first.$1, r.first.$2],
      ],
  ],
}, about);

/// Square metres inside a ring of a town or a region, good to about one percent.
double ringArea(List<Point> ring) {
  if (ring.length < 3) return 0;
  final k = math.cos(ring.first.$2 * math.pi / 180);
  var sum = 0.0;
  for (var i = 0; i < ring.length; i++) {
    final a = ring[i], b = ring[(i + 1) % ring.length];
    sum += (a.$1 - ring.first.$1) * (b.$2 - ring.first.$2) - (b.$1 - ring.first.$1) * (a.$2 - ring.first.$2);
  }
  return sum.abs() / 2 * k * 111320 * 110574;
}
