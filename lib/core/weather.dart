import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import 'clock.dart';
import 'errors.dart';
import 'net/client.dart';
import 'point.dart';
import 'words/words.dart';

/// One hour of the forecast. What the service did not say is null.
class WeatherHour {
  const WeatherHour(this.at, {this.heat, this.feels, this.rain, this.wet, this.cloud, this.wind, this.uv, this.code});

  /// Unix seconds.
  final int at;

  /// Degrees Celsius.
  final double? heat, feels;

  /// Millimetres in the hour, and how likely, 0 to 100.
  final double? rain, wet;

  /// 0 to 100.
  final double? cloud;

  /// Metres a second.
  final double? wind;
  final double? uv;

  /// WMO code.
  final int? code;

  bool get rainy => (rain ?? 0) >= 0.2 && (wet ?? 100) >= 40;
}

/// The weather of a place for some days, from Open-Meteo, asked with the place rounded to 10 km.
class Weather {
  const Weather(this.hours, {this.from = 0, this.air = const {}});
  final List<WeatherHour> hours;

  /// When it was asked, Unix seconds.
  final int from;

  /// Fine dust as the European or US index by hour, where known.
  final Map<int, double> air;

  WeatherHour? at(int when) {
    WeatherHour? best;
    for (final h in hours) {
      if (h.at <= when && when - h.at < 5400) best = h;
    }
    return best;
  }

  WeatherHour? get now => at(Clock.unix);
  double? airAt(int when) => air[when ~/ 3600 * 3600];

  static Weather read(Object? json, {Object? air, int from = 0}) {
    final h = (json is Map ? json['hourly'] : null) as Map? ?? const {};
    final t = (h['time'] as List?) ?? const [];
    double? n(String k, int i) => ((h[k] as List?)?.elementAtOrNull(i) as num?)?.toDouble();
    final a = (air is Map ? air['hourly'] : null) as Map? ?? const {};
    final at = (a['time'] as List?) ?? const [], us = (a['us_aqi'] as List?) ?? const [];
    return Weather(
      [
        for (var i = 0; i < t.length; i++)
          if (t[i] is num)
            WeatherHour(
              (t[i] as num).toInt(),
              heat: n('temperature_2m', i),
              feels: n('apparent_temperature', i),
              rain: n('precipitation', i),
              wet: n('precipitation_probability', i),
              cloud: n('cloud_cover', i),
              wind: n('wind_speed_10m', i),
              uv: n('uv_index', i),
              code: n('weather_code', i)?.toInt(),
            ),
      ],
      from: from,
      air: {
        for (var i = 0; i < math.min(at.length, us.length); i++)
          if (at[i] is num && us[i] is num) (at[i] as num).toInt(): (us[i] as num).toDouble(),
      },
    );
  }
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

/// How the air is, by the US index.
String airSays(double aqi) => aqi <= 50
    ? w('good')
    : aqi <= 100
    ? w('fair')
    : aqi <= 150
    ? w('bad for sensitive people')
    : aqi <= 200
    ? w('unhealthy')
    : w('very unhealthy');

/// The weather of a place. Ask with a place that is rounded already (`rounded` in `client.dart`), so all pages share one answer.
final weatherProvider = FutureProvider.autoDispose.family<Weather, Point>((ref, at) async {
  final (lon, lat) = rounded(at.$1, at.$2);
  final client = ref.watch(clientProvider);
  const keep = Duration(minutes: 40);
  final a = await client.get(
    Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '$lat',
      'longitude': '$lon',
      'hourly': 'temperature_2m,apparent_temperature,precipitation,precipitation_probability,cloud_cover,wind_speed_10m,uv_index,weather_code',
      'wind_speed_unit': 'ms',
      'timeformat': 'unixtime',
      'timezone': 'GMT',
      'past_hours': '1',
      'forecast_days': '7',
    }),
    why: Why.weather,
    keep: keep,
  );
  if (a.status != 200) throw AppFailure('weather', w('The weather did not answer.'));
  Object? air;
  try {
    final b = await client.get(
      Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
        'latitude': '$lat',
        'longitude': '$lon',
        'hourly': 'us_aqi,pm2_5',
        'timeformat': 'unixtime',
        'timezone': 'GMT',
        'forecast_days': '5',
      }),
      why: Why.weather,
      keep: keep,
    );
    if (b.status == 200) air = b.json;
  } on AppFailure {
    air = null; // the weather alone is good, too
  }
  return Weather.read(a.json, air: air, from: a.from ?? Clock.unix);
});

/// The place as the weather is asked for.
Point weatherAt(Point p) => rounded(p.$1, p.$2);
