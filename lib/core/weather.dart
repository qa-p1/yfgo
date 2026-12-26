import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import 'clock.dart';
import 'errors.dart';
import 'net/client.dart';
import 'point.dart';
import 'words/words.dart';

/// The weather of one hour. What is null is not known.
class WeatherHour {
  const WeatherHour({
    required this.when,
    this.heat,
    this.feels,
    this.rain,
    this.chance,
    this.wind,
    this.gust,
    this.windFrom,
    this.uv,
    this.code,
    this.clouds,
    this.air,
  });

  /// Its start, Unix seconds.
  final int when;

  /// Degrees Celsius.
  final double? heat, feels;

  /// Millimetres in the hour, and how likely it is in percent.
  final double? rain, chance;

  /// Metres a second, and the direction it comes from.
  final double? wind, gust, windFrom;
  final double? uv;

  /// Of the World Meteorological Organization: 0 clear, 61 rain, 95 thunder.
  final int? code;
  final double? clouds;

  /// The European index of the air: up to 20 is good, over 100 is very bad.
  final double? air;

  bool get wet => (rain ?? 0) >= 0.2;
}

class Forecast {
  const Forecast(this.hours, {this.from = '', this.asked = 0});
  final List<WeatherHour> hours;

  /// Who said it, for the credit.
  final String from;

  /// When it was asked, Unix seconds.
  final int asked;

  /// The hour of a moment, null when it is too far ahead or gone.
  WeatherHour? at(int when) {
    for (final h in hours) {
      if (when >= h.when && when < h.when + 3600) return h;
    }
    return null;
  }

  WeatherHour? get now => at(Clock.unix);

  /// Day by day, at a place whose clock is [offset] seconds before UTC. Only days of which at least a third is known.
  List<WeatherDay> days(int offset) {
    final by = <int, List<WeatherHour>>{};
    for (final h in hours) {
      (by[(h.when + offset) ~/ 86400] ??= []).add(h);
    }
    return [
      for (final MapEntry(:key, :value) in by.entries)
        if (value.length >= 8) WeatherDay(key * 86400 - offset, value),
    ];
  }

  /// When it begins to rain, or when it ends if it rains now, within [within] hours. Null when nothing changes.
  (int when, bool begins)? turnOfRain({int within = 12}) {
    final here = now;
    if (here == null) return null;
    for (final h in hours) {
      if (h.when <= here.when || h.when > here.when + within * 3600) continue;
      if (h.wet != here.wet) return (h.when, h.wet);
    }
    return null;
  }
}

/// One day of a forecast, made from its hours.
class WeatherDay {
  WeatherDay(this.begins, this.hours);

  /// Midnight there, in Unix seconds.
  final int begins;
  final List<WeatherHour> hours;

  Iterable<double> get _heat => hours.map((h) => h.heat).nonNulls;
  double? get high => _heat.isEmpty ? null : _heat.reduce((a, b) => a > b ? a : b);
  double? get low => _heat.isEmpty ? null : _heat.reduce((a, b) => a < b ? a : b);
  double get rain => hours.fold(0, (a, h) => a + (h.rain ?? 0));
  double get chance => hours.fold(0, (a, h) => (h.chance ?? 0) > a ? h.chance! : a);

  /// What the day is like: thunder or snow when there is some, rain when it is worth an umbrella, else the usual sky of the light hours.
  int? get code {
    final codes = hours.map((h) => h.code).nonNulls.toList();
    if (codes.isEmpty) return rain >= 1 ? 61 : null;
    final most = codes.reduce((a, b) => a > b ? a : b);
    if (most >= 95 || (most >= 71 && most <= 77)) return most;
    if (rain >= 1) return 61;
    final light = [for (final h in hours.skip(8).take(10)) ?h.code].where((c) => c < 50).toList()..sort();
    return light.isEmpty ? codes.first : light[light.length ~/ 2];
  }
}

/// The forecast of a place. Only its place to 10 km leaves the device.
final weatherProvider = FutureProvider.autoDispose.family<Forecast, Point>((ref, near) async {
  final link = ref.keepAlive();
  try {
    final f = await askWeather(ref.read(clientProvider), near);
    // Kept for a while after the last page that shows it, and not longer when one comes back meanwhile.
    Timer? later;
    ref
      ..onCancel(() => later = Timer(const Duration(minutes: 20), link.close))
      ..onResume(() => later?.cancel())
      ..onDispose(() => later?.cancel());
    return f;
  } on Object {
    link.close(); // a failure is not kept: who asks again gets an answer
    rethrow;
  }
}, retry: (_, _) => null);

/// The key for [weatherProvider]: all places of the same 10 km share one answer.
Point weatherAt(Point p) => rounded(p.$1, p.$2);

Future<Forecast> askWeather(YfClient client, Point near) async {
  final (lon, lat) = rounded(near.$1, near.$2);
  // The air is a second question, asked beside the first. Without it the rest is still good, so it never holds it up.
  final air = _askAir(client, lon, lat);
  try {
    final a = await client.get(
      Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': '$lat',
        'longitude': '$lon',
        'hourly':
            'temperature_2m,apparent_temperature,precipitation,precipitation_probability,wind_speed_10m,wind_gusts_10m,'
            'wind_direction_10m,uv_index,weather_code,cloud_cover',
        'wind_speed_unit': 'ms',
        'timeformat': 'unixtime',
        'timezone': 'UTC',
        'forecast_days': '10',
      }),
      why: Why.weather,
      keep: const Duration(minutes: 40),
      limit: _patience,
    );
    if (a.status != 200) throw const AppFailure('net', '');
    return readOpenMeteo(a.json, await air, a.from ?? Clock.unix);
  } on OnlyOffline {
    rethrow;
  } on Object {
    // Many phones of a network share one address, so "too many asked" is an everyday answer. The next one is asked at once.
    final a = await client.get(
      Uri.https('api.met.no', '/weatherapi/locationforecast/2.0/compact', {'lat': '$lat', 'lon': '$lon'}),
      why: Why.weather,
      keep: const Duration(minutes: 60),
    );
    return readMetNo(a.json, a.from ?? Clock.unix, await air);
  }
}

/// How long the first service may take before the second one is asked. Shorter than the pause after "too many asked".
const _patience = Duration(seconds: 6);

Future<Map<int, double>> _askAir(YfClient client, double lon, double lat) async {
  try {
    final q = await client.get(
      Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
        'latitude': '$lat',
        'longitude': '$lon',
        'hourly': 'european_aqi',
        'timeformat': 'unixtime',
        'timezone': 'UTC',
        'forecast_days': '7',
      }),
      why: Why.weather,
      keep: const Duration(hours: 2),
      limit: _patience,
    );
    return q.status == 200 ? readAir(q.json) : const {};
  } on Object {
    return const {};
  }
}

double? _n(Object? v) => (v as num?)?.toDouble();

Map<int, double> readAir(Object? json) {
  final h = ((json as Map)['hourly'] as Map).cast<String, Object?>();
  final t = (h['time']! as List).cast<num>(), v = h['european_aqi']! as List;
  return {
    for (final (i, w) in t.indexed)
      if (i < v.length && v[i] != null) w.toInt(): (v[i] as num).toDouble(),
  };
}

Forecast readOpenMeteo(Object? json, Map<int, double> air, int asked) {
  final h = ((json as Map)['hourly'] as Map).cast<String, Object?>();
  final t = (h['time']! as List).cast<num>();
  Object? v(String k, int i) {
    final l = h[k] as List?;
    return l == null || i >= l.length ? null : l[i];
  }

  return Forecast(
    [
      for (final (i, w) in t.indexed)
        WeatherHour(
          when: w.toInt(),
          heat: _n(v('temperature_2m', i)),
          feels: _n(v('apparent_temperature', i)),
          rain: _n(v('precipitation', i)),
          chance: _n(v('precipitation_probability', i)),
          wind: _n(v('wind_speed_10m', i)),
          gust: _n(v('wind_gusts_10m', i)),
          windFrom: _n(v('wind_direction_10m', i)),
          uv: _n(v('uv_index', i)),
          code: (v('weather_code', i) as num?)?.toInt(),
          clouds: _n(v('cloud_cover', i)),
          air: air[w.toInt()],
        ),
    ],
    from: 'Open-Meteo',
    asked: asked,
  );
}

Forecast readMetNo(Object? json, int asked, [Map<int, double> air = const {}]) {
  final l = (((json as Map)['properties'] as Map)['timeseries'] as List).cast<Map>(), hours = <WeatherHour>[];
  for (final (i, x) in l.indexed) {
    final data = x['data'] as Map, now = (data['instant'] as Map)['details'] as Map;
    final when = DateTime.parse(x['time'] as String).millisecondsSinceEpoch ~/ 1000;
    // Hour by hour for two and a half days, then in steps of six hours, which are told as six hours each.
    final one = data['next_1_hours'] as Map?, six = data['next_6_hours'] as Map?, next = one ?? six;
    if (next == null) continue;
    final many = one != null ? 1 : 6, heat = _n(now['air_temperature']);
    final after = i + 1 < l.length
        ? _n((((l[i + 1]['data'] as Map)['instant'] as Map)['details'] as Map)['air_temperature'])
        : null;
    final rain = _n((next['details'] as Map?)?['precipitation_amount']);
    for (var h = 0; h < many; h++) {
      hours.add(
        WeatherHour(
          when: when + h * 3600,
          heat: heat == null || after == null ? heat : heat + (after - heat) * h / many,
          wind: _n(now['wind_speed']),
          windFrom: _n(now['wind_from_direction']),
          clouds: _n(now['cloud_area_fraction']),
          rain: rain == null ? null : rain / many,
          code: codeOfSymbol('${(next['summary'] as Map?)?['symbol_code'] ?? ''}'),
          air: air[when + h * 3600],
        ),
      );
    }
  }
  return Forecast(hours, from: 'MET Norway', asked: asked);
}

/// The number that Open-Meteo has for the sky, from the word that MET Norway has.
int? codeOfSymbol(String symbol) {
  final s = symbol.split('_').first;
  if (s.isEmpty) return null;
  if (s.contains('thunder')) return 95;
  if (s.contains('snow') || s.contains('sleet')) return 73;
  if (s.contains('rain')) return s.startsWith('light') ? 51 : 63;
  return switch (s) {
    'clearsky' => 0,
    'fair' => 1,
    'partlycloudy' => 2,
    'fog' => 45,
    _ => 3,
  };
}

/// The sky in words and as a sign, by its WMO code.
(String, IconData) skySays(int? code, {bool night = false}) => switch (code) {
  0 => (w('Clear'), night ? PhFill.moonStars : PhFill.sun),
  1 || 2 => (w('Some clouds'), night ? PhFill.cloudMoon : PhFill.cloudSun),
  3 => (w('Cloudy'), PhFill.cloud),
  45 || 48 => (w('Fog'), PhFill.cloudFog),
  51 || 53 || 55 || 56 || 57 => (w('Drizzle'), PhFill.cloudRain),
  61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => (w('Rain'), PhFill.cloudRain),
  71 || 73 || 75 || 77 || 85 || 86 => (w('Snow'), PhFill.cloudSnow),
  95 || 96 || 99 => (w('Thunderstorm'), PhFill.cloudLightning),
  _ => (w('Weather'), PhFill.cloudSun),
};

/// How the air is, by the European index.
String airSays(double index) => index <= 20
    ? w('good')
    : index <= 40
    ? w('fair')
    : index <= 60
    ? w('moderate')
    : index <= 80
    ? w('poor')
    : index <= 100
    ? w('very poor')
    : w('extremely poor');
