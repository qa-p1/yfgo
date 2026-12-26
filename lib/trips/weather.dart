import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/net/client.dart';
import 'trip.dart';

/// One day: degrees Celsius and millimetres.
class DayWeather {
  const DayWeather(this.day, this.low, this.high, this.rain);

  /// Days since 1970.
  final int day;
  final double low, high, rain;
}

/// The weather of a trip: the forecast when it is near, and else that of the same days a year before, which is said.
class TripWeather {
  const TripWeather(this.days, {this.lastYear = false});
  final List<DayWeather> days;
  final bool lastYear;
  double? get low => days.isEmpty ? null : days.map((d) => d.low).reduce((a, b) => a < b ? a : b);
  double? get high => days.isEmpty ? null : days.map((d) => d.high).reduce((a, b) => a > b ? a : b);
  int get wetDays => days.where((d) => d.rain >= 1).length;
}

String _iso(int day) =>
    DateTime.fromMillisecondsSinceEpoch(day * 86400000, isUtc: true).toIso8601String().substring(0, 10);

/// Reads the daily lists of Open-Meteo. [shift] days are added, for the same days a year before.
List<DayWeather> readDays(Object? json, {int shift = 0}) {
  final d = json is Map ? json['daily'] : null;
  if (d is! Map) return const [];
  final t = d['time'] as List? ?? const [], lo = d['temperature_2m_min'] as List? ?? const [];
  final hi = d['temperature_2m_max'] as List? ?? const [], r = d['precipitation_sum'] as List? ?? const [];
  return [
    for (var i = 0; i < t.length && i < lo.length && i < hi.length; i++)
      if (lo[i] is num && hi[i] is num)
        DayWeather(
          DateTime.parse('${t[i]}T00:00:00Z').millisecondsSinceEpoch ~/ 86400000 + shift,
          (lo[i] as num).toDouble(),
          (hi[i] as num).toDouble(),
          i < r.length && r[i] is num ? (r[i] as num).toDouble() : 0,
        ),
  ];
}

/// The days [from] to [to], counted from 1970. [old] ones are in the archive.
Uri daysAddress(double lat, double lon, int from, int to, {required bool old}) =>
    Uri.https(old ? 'archive-api.open-meteo.com' : 'api.open-meteo.com', old ? '/v1/archive' : '/v1/forecast', {
      'latitude': '$lat',
      'longitude': '$lon',
      'daily': 'temperature_2m_max,temperature_2m_min,precipitation_sum',
      'timezone': 'auto',
      'start_date': _iso(from),
      'end_date': _iso(to),
    });

/// Asked with the place rounded to 10 km. Null when nobody could be asked.
final tripWeather = FutureProvider.autoDispose.family<TripWeather?, String>((ref, id) async {
  final t = ref.watch(tripProvider(id));
  if (t == null) return null;
  final (lon, lat) = rounded(t.where.at.$1, t.where.at.$2);
  final today = Clock.unix ~/ 86400, near = t.first + t.days - 1 <= today + 14;
  final gone = t.first + t.days - 1 < today;
  final shift = near || gone ? 0 : 364;
  final from = t.first - shift, to = from + (t.days - 1).clamp(0, 30);
  try {
    final a = await ref
        .read(clientProvider)
        .get(
          daysAddress(lat, lon, from, to, old: !near || gone),
          why: Why.weather,
          keep: near ? const Duration(hours: 6) : const Duration(days: 30),
        );
    if (a.status != 200) return null;
    final l = readDays(jsonDecode(a.text), shift: shift);
    return l.isEmpty ? null : TripWeather(l, lastYear: shift > 0);
  } on Object {
    return null;
  }
}, retry: (_, _) => null);
