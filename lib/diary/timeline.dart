import 'dart:convert';

import '../core/point.dart';
import 'diary.dart';

/// Reads the files in which Google gives the Timeline: the one that a phone exports today (Android and iPhone write it differently),
/// and the older ones of Takeout. What it does not know it leaves out.
List<Seen> readTimeline(String text) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    return const [];
  }
  final out = <Seen>[];
  if (j is List) {
    // iPhone: a list of parts, each with its times and a visit, an activity or a path.
    for (final x in j.whereType<Map<Object?, Object?>>()) {
      _part(x, out);
    }
  } else if (j is Map) {
    for (final x in (j['semanticSegments'] as List?)?.whereType<Map<Object?, Object?>>() ?? const <Map>[]) {
      _part(x, out);
    }
    for (final x in (j['rawSignals'] as List?)?.whereType<Map<Object?, Object?>>() ?? const <Map>[]) {
      final p = x['position'];
      if (p is Map) _add(out, _point(p['LatLng']), _when(p['timestamp']), off: _n(p['accuracyMeters']));
    }
    // Takeout: Records.json.
    for (final x in (j['locations'] as List?)?.whereType<Map<Object?, Object?>>() ?? const <Map>[]) {
      _add(
        out,
        _e7(x['latitudeE7'], x['longitudeE7']),
        _when(x['timestamp']) ?? _millis(x['timestampMs']),
        off: _n(x['accuracy']),
        height: _n(x['altitude']),
      );
    }
    // Takeout: a file for each month.
    for (final x in (j['timelineObjects'] as List?)?.whereType<Map<Object?, Object?>>() ?? const <Map>[]) {
      final visit = x['placeVisit'], move = x['activitySegment'];
      if (visit is Map) {
        final l = visit['location'], t = visit['duration'];
        if (l is Map && t is Map) _stay(out, _e7(l['latitudeE7'], l['longitudeE7']), _start(t), _end(t));
      }
      if (move is Map && move['duration'] is Map) {
        final t = move['duration'] as Map, a = move['startLocation'], b = move['endLocation'];
        final way = [
          if (a is Map) _e7(a['latitudeE7'], a['longitudeE7']),
          for (final p in ((move['waypointPath'] as Map?)?['waypoints'] as List?)?.whereType<Map>() ?? const <Map>[])
            _e7(p['latE7'], p['lngE7']),
          if (b is Map) _e7(b['latitudeE7'], b['longitudeE7']),
        ].nonNulls.toList();
        _way(out, way, _start(t), _end(t));
      }
    }
  }
  out.sort((a, b) => a.when.compareTo(b.when));
  return out;
}

double? _start(Map t) => _when(t['startTimestamp']) ?? _millis(t['startTimestampMs']);
double? _end(Map t) => _when(t['endTimestamp']) ?? _millis(t['endTimestampMs']);

void _part(Map<Object?, Object?> x, List<Seen> out) {
  final from = _when(x['startTime']), to = _when(x['endTime']);
  if (from == null) return;
  final visit = x['visit'], move = x['activity'], path = x['timelinePath'];
  if (visit is Map) {
    final top = visit['topCandidate'], l = top is Map ? top['placeLocation'] : null;
    _stay(out, _point(l is Map ? l['latLng'] : l), from, to);
  } else if (move is Map) {
    final a = move['start'], b = move['end'];
    _way(out, [_point(a is Map ? a['latLng'] : a), _point(b is Map ? b['latLng'] : b)].nonNulls.toList(), from, to);
  }
  if (path is List) {
    for (final p in path.whereType<Map<Object?, Object?>>()) {
      final after = _n(p['durationMinutesOffsetFromStartTime']);
      _add(out, _point(p['point']), _when(p['time']) ?? (after == null ? null : from + after * 60));
    }
  }
}

/// A visit is told as standing there every ten minutes.
void _stay(List<Seen> out, Point? at, double? from, double? to) {
  if (at == null || from == null) return;
  final end = to ?? from;
  for (var t = from; t < end && t < from + 3 * 86400; t += 600) {
    _add(out, at, t, off: 20);
  }
  _add(out, at, end, off: 20);
}

/// A way of which only some points are known: the times lie between, by how far each one is.
void _way(List<Seen> out, List<Point> l, double? from, double? to) {
  if (l.isEmpty || from == null || to == null || to < from) return;
  final far = [0.0];
  for (var i = 1; i < l.length; i++) {
    far.add(far.last + metresBetween(l[i - 1], l[i]));
  }
  for (final (i, p) in l.indexed) {
    _add(out, p, from + (to - from) * (far.last == 0 ? 0 : far[i] / far.last), off: 40);
  }
}

void _add(List<Seen> out, Point? at, double? when, {double? off, double? height}) {
  if (at == null || when == null || when <= 0 || (off ?? 0) > 1000) return;
  out.add(Seen(at, when, off: off ?? 30, height: height));
}

double? _n(Object? x) => x is num ? x.toDouble() : double.tryParse('${x ?? ''}');
double? _millis(Object? x) => _n(x) == null ? null : _n(x)! / 1000;

double? _when(Object? x) {
  final t = x is String ? DateTime.tryParse(x) : null;
  return t == null ? null : t.millisecondsSinceEpoch / 1000;
}

Point? _e7(Object? lat, Object? lon) => lat is num && lon is num ? _fine(lon / 1e7, lat / 1e7) : null;

/// "geo:28.63,77.21", "28.63°, 77.21°" or "28.63, 77.21".
Point? _point(Object? x) {
  if (x is! String) return null;
  final l = RegExp(r'-?\d+(?:\.\d+)?').allMatches(x).map((m) => double.parse(m[0]!)).toList();
  return l.length < 2 ? null : _fine(l[1], l[0]);
}

Point? _fine(double lon, double lat) =>
    lon.abs() <= 180 && lat.abs() <= 90 && (lon != 0 || lat != 0) ? (lon, lat) : null;
