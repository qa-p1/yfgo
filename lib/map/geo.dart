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
