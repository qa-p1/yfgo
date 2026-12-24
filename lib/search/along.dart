import 'dart:math' as math;

import '../core/bridge/api/area.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/words/words.dart';
import '../world/regions.dart';

/// A place on the way, with the seconds that it really adds: there and on to the target, less the way without it.
class AlongHit {
  const AlongHit(this.place, this.metres, this.adds);
  final YfPlace place;

  /// From the start of the way, as the crow flies.
  final double metres;
  final double adds;
}

/// Finds places on the way from here to there: works out the way first.
Future<List<AlongHit>> alongTrip(
  Engine e, {
  required Point from,
  required Point to,
  required YfFilter only,
  required YfStop stop,
  YfBy by = YfBy.car,
}) async {
  final roads = e.roads;
  if (roads == null) throw AppFailure('no-streets', w('Streets are not saved here, so the way is not known.'));
  final ways = await roads.ways(
    trip: YfTrip.simple(stops: [from, to], by: by, wish: YfWish.fast, when: Clock.unix),
    stop: stop,
  );
  if (ways.isEmpty) return const [];
  return alongWay(e, line: pointsOf(ways.first.line()), to: to, only: only, by: by, stop: stop);
}

/// Finds places in a band around a way, and sorts the best twenty by the minutes that they really add.
Future<List<AlongHit>> alongWay(
  Engine e, {
  required List<Point> line,
  required Point to,
  required YfFilter only,
  required YfStop stop,
  YfBy by = YfBy.car,
}) async {
  final index = e.index, roads = e.roads;
  if (index == null || roads == null || line.length < 2) return const [];
  final whole = _length(line);
  final slow = by == YfBy.walk;
  final band = YfShape.band(line: line, metres: slow ? 250 : math.min(1500, 400 + whole / 60), stops: const []);
  final filter = YfFilter(flags: only.flags, open: only.open, kinds: only.kinds, shape: band.toJson());
  // Asked at some points of the way, or the places near the start would take every row.
  final spots = (whole / 4000).ceil().clamp(1, 10);
  final found = <int, YfNear>{};
  for (var i = 0; i < spots; i++) {
    final p = pointAlong(line, whole * (i + 0.5) / spots);
    final l = await index.near(
      lon: p.$1,
      lat: p.$2,
      only: filter,
      within: math.max(1500, whole / spots),
      most: 24,
      when: Clock.unix,
    );
    if (stop.stopped()) throw AppFailure.of(const YfError(code: 'stopped', text: ''));
    for (final n in l) {
      found.putIfAbsent(n.place.id, () => n);
    }
  }
  if (found.isEmpty) return const [];
  final near = [for (final n in found.values) (fromLine(line, (n.place.lon, n.place.lat)), n.place)]
    ..sort((a, b) => a.$1.compareTo(b.$1));
  final best = near.take(20).toList();
  final n = best.length + 2;
  final t = await roads.table(stops: [line.first, to, for (final (_, p) in best) (p.lon, p.lat)], by: by, stop: stop);
  final straight = t[1];
  final out = [
    for (final (i, (_, p)) in best.indexed)
      AlongHit(p, metresBetween(line.first, (p.lon, p.lat)), math.max(0, t[i + 2] + t[(i + 2) * n + 1] - straight)),
  ];
  return out.where((a) => a.adds < 3600).toList()..sort((a, b) => a.adds.compareTo(b.adds));
}

double _length(List<Point> l) {
  var m = 0.0;
  for (var i = 1; i < l.length; i++) {
    m += metresBetween(l[i - 1], l[i]);
  }
  return m;
}

/// The point after so many metres of a line.
Point pointAlong(List<Point> l, double metres) {
  var left = metres;
  for (var i = 1; i < l.length; i++) {
    final d = metresBetween(l[i - 1], l[i]);
    if (d >= left && d > 0) {
      final k = left / d, a = l[i - 1], b = l[i];
      return (a.$1 + (b.$1 - a.$1) * k, a.$2 + (b.$2 - a.$2) * k);
    }
    left -= d;
  }
  return l.last;
}

/// Metres from a point to a line.
double fromLine(List<Point> l, Point p) {
  var best = double.infinity;
  final kx = math.cos(p.$2 * math.pi / 180) * 111320, ky = 110540.0;
  for (var i = 1; i < l.length; i++) {
    final ax = (l[i - 1].$1 - p.$1) * kx, ay = (l[i - 1].$2 - p.$2) * ky;
    final bx = (l[i].$1 - p.$1) * kx, by = (l[i].$2 - p.$2) * ky;
    final dx = bx - ax, dy = by - ay, len = dx * dx + dy * dy;
    final t = len == 0 ? 0.0 : (-(ax * dx + ay * dy) / len).clamp(0.0, 1.0);
    final x = ax + dx * t, y = ay + dy * t;
    best = math.min(best, math.sqrt(x * x + y * y));
  }
  return best;
}
