import 'dart:math' as math;

/// (longitude, latitude) in degrees, everywhere in the app and in the core.
typedef Point = (double, double);

const _earth = 6371008.8;
double _rad(double d) => d * math.pi / 180;

/// Metres between two points over the globe.
double metresBetween(Point a, Point b) {
  final la = _rad(a.$2), lb = _rad(b.$2);
  final dy = math.sin((lb - la) / 2), dx = math.sin(_rad(b.$1 - a.$1) / 2);
  return 2 * _earth * math.asin(math.min(1, math.sqrt(dy * dy + math.cos(la) * math.cos(lb) * dx * dx)));
}

/// The direction from one point to another: 0 is north, 90 is east.
double bearingTo(Point a, Point b) {
  final la = _rad(a.$2), lb = _rad(b.$2), dx = _rad(b.$1 - a.$1);
  final y = math.sin(dx) * math.cos(lb);
  final x = math.cos(la) * math.sin(lb) - math.sin(la) * math.cos(lb) * math.cos(dx);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// The point so many metres away in a direction.
Point goFrom(Point p, double bearing, double metres) {
  final d = metres / _earth, b = _rad(bearing), la = _rad(p.$2);
  final lb = math.asin(math.sin(la) * math.cos(d) + math.cos(la) * math.sin(d) * math.cos(b));
  final l =
      _rad(p.$1) + math.atan2(math.sin(b) * math.sin(d) * math.cos(la), math.cos(d) - math.sin(la) * math.sin(lb));
  return ((l * 180 / math.pi + 540) % 360 - 180, lb * 180 / math.pi);
}

/// A ring around a point, closed.
List<Point> ringAround(Point p, double metres, [int corners = 64]) => [
  for (var i = 0; i <= corners; i++) goFrom(p, i % corners * 360 / corners, metres),
];

/// Pairs from the flat list `lon, lat, lon, lat` that the core gives.
List<Point> pointsOf(List<double> flat) => [for (var i = 0; i + 1 < flat.length; i += 2) (flat[i], flat[i + 1])];
