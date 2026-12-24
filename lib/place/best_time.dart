import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/sky.dart';
import '../core/hours.dart';
import '../core/point.dart';
import '../core/weather.dart';
import '../core/words/words.dart';

/// How good one hour is for a visit, with what speaks for it.
@immutable
class GoodHour {
  const GoodHour(this.at, this.good, {this.open = true, this.why = const []});

  /// Unix seconds, the start of the hour.
  final int at;

  /// 0 to 1. 0 when it is closed.
  final double good;
  final bool open;
  final List<String> why;
}

/// The best time in the next hours, and the hours it was chosen from.
class BestTime {
  const BestTime(this.hours, this.from, this.to, this.why, {this.sun, this.withWeather = false});
  final List<GoodHour> hours;

  /// Null when it is never open in this time.
  final int? from, to;
  final List<String> why;

  /// Sunset of that day.
  final int? sun;
  final bool withWeather;
}

/// Puts hours, sun, shade and the forecast together. [inShade] says whether the place lies in the shade of buildings at a
/// moment; null when that is not known.
BestTime bestTime(
  Point at, {
  required int now,
  YfHours? hours,
  Forecast? weather,
  bool outside = true,
  bool Function(int when)? inShade,
  int next = 30,
}) {
  final list = <GoodHour>[], zone = OpenHours.zone(at.$1, at.$2, now);
  // Whole hours by the clock of the place.
  final start = (now + zone) ~/ 3600 * 3600 - zone;
  int? sunset;
  for (var i = 0; i < next; i++) {
    final from = start + i * 3600, mid = from + 1800;
    final date = yfDateAt(lon: at.$1, lat: at.$2, when: mid);
    final day = yfSunDay(lon: at.$1, lat: at.$2, date: date), sun = yfSun(lon: at.$1, lat: at.$2, when: mid);
    final open = hours == null ? null : hours.now(when: mid).open;
    // Without hours only the light says when to go: nobody is sent somewhere at night.
    if (open == YfOpen.no || (hours == null && outside && sun.height < -3)) {
      list.add(GoodHour(from, 0, open: open != YfOpen.no));
      continue;
    }
    final why = <String>[], h = weather?.at(mid);
    var good = 0.45;
    final feels = h?.feels ?? h?.heat;
    if (outside) {
      if (sun.height < -3) good -= 0.3;
      final golden = [day.goldenMorning, day.goldenEvening].any((g) => g != null && mid >= g.from && mid <= g.to);
      if (golden) {
        good += 0.28;
        why.add(w('low light for photos'));
      } else if (sun.height > 8 && sun.height < 30) {
        good += 0.1;
      }
      if (feels != null) {
        // 21 degrees is what most people like for walking around.
        good += 0.22 - math.min(0.55, (feels - 21).abs() / 26);
        if ((feels - 21).abs() < 5) why.add(w('mild'));
        if (feels > 32 && (inShade?.call(mid) ?? false)) {
          good += 0.15;
          why.add(w('in the shade'));
        }
        if (feels > 32 && sun.height < 25) why.add(w('cooler than at noon'));
      } else if (sun.height > 55) {
        good -= 0.12; // the sun is hard then nearly everywhere
      }
      if ((h?.uv ?? 0) >= 8) good -= 0.1;
      if (h?.wet ?? false) good -= 0.5;
      final air = h?.air;
      if (air != null && air > 80) good -= 0.08;
    } else if (h?.wet ?? false) {
      good += 0.1; // a good hour for a museum
      why.add(w('dry inside while it rains'));
    }
    if (hours != null && open == YfOpen.yes) {
      final until = hours.now(when: mid).until;
      if (until != null && until - mid < 3600) {
        good -= 0.25;
      } else {
        why.insert(0, w('open'));
      }
    }
    list.add(GoodHour(from, good.clamp(0.05, 1).toDouble(), why: why));
  }
  if (!list.any((h) => h.good > 0.05)) return BestTime(list, null, null, const [], withWeather: weather != null);
  // Two hours in a row, and rather sooner than later when they are as good.
  var best = 0, most = -1.0;
  for (var i = 0; i < list.length; i++) {
    final b = i + 1 < list.length ? list[i + 1].good : 0.0;
    final s = list[i].good + 0.5 * b - i * 0.004;
    if (list[i].good > 0.05 && s > most) (best, most) = (i, s);
  }
  var end = best + 1;
  while (end < list.length && end - best < 3 && list[end].good >= list[best].good * 0.88) {
    end++;
  }
  final d = yfSunDay(
    lon: at.$1,
    lat: at.$2,
    date: yfDateAt(lon: at.$1, lat: at.$2, when: list[best].at),
  );
  sunset = d.set_;
  var from = list[best].at;
  if (from < now) from = now;
  return BestTime(
    list,
    from,
    list[end - 1].at + 3600,
    list[best].why.toSet().toList(),
    sun: sunset,
    withWeather: weather != null,
  );
}

/// The hours of a place, when they can be read.
YfHours? hoursOf(String text, Point at) => OpenHours.of(text, at.$1, at.$2);
