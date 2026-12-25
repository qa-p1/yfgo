import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/garage.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/weather.dart';
import '../core/words/amounts.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'trip.dart';

/// One line that matters, and what helps.
class Advice {
  const Advice(this.key, this.text, {this.travel, this.wish, this.instead});

  /// The same thing is not said twice on a day.
  final String key;
  final String text;

  /// A tap changes to this kind of travel, this wish, or this other place that is open.
  final Travel? travel;
  final YfWish? wish;
  final Spot? instead;
}

/// What is told about the hours of the target. [open] is another place of its kind that is open then.
Advice? aboutHours(YfAdvice a, int arrive, Amounts m, {Spot? open}) => switch (a.kind) {
  YfAdviceKind.late_ when a.at != null => Advice(
    'hours',
    w('Closes at {time}, you arrive at {arrive}.', {'time': m.hour(a.at!.toInt()), 'arrive': m.hour(arrive)}),
    instead: open,
  ),
  YfAdviceKind.tight when a.at != null => Advice(
    'hours',
    w('Closes at {time}. That leaves you {n} min.', {'time': m.hour(a.at!.toInt()), 'n': a.minutes}),
  ),
  YfAdviceKind.early when a.opens != null => Advice(
    'hours',
    w('Opens at {time}, you arrive at {arrive}.', {'time': m.hour(a.opens!.toInt()), 'arrive': m.hour(arrive)}),
    instead: open,
  ),
  YfAdviceKind.closed => Advice('hours', w('Closed when you arrive.'), instead: open),
  _ => null,
};

/// Which way is wiser: one line, and only if it matters. [times] are the seconds of each kind that was found.
Advice? wiser(Travel now, Map<Travel, double> times, {WeatherHour? weather, double parking = 0, Money2? money}) {
  final mine = times[now];
  if (mine == null) return null;
  int minutes(double s) => (s / 60).round();
  final metro = times[Travel.metro], walk = times[Travel.walk], bike = times[Travel.bike];
  final motor = now == Travel.car || now == Travel.moto, outside = now == Travel.walk || now == Travel.bike;
  final wet = weather?.wet ?? false, hot = (weather?.feels ?? weather?.heat ?? 0) >= 36;
  final bad = (weather?.air ?? 0) >= 100;
  if (motor) {
    if (walk != null && !wet && !hot && walk <= 15 * 60 && walk - mine <= 6 * 60) {
      return Advice(
        'walk',
        w('On foot it is {n} min, and you need no parking.', {'n': minutes(walk)}),
        travel: Travel.walk,
      );
    }
    if (metro != null) {
      final more = minutes(metro) - minutes(mine);
      final park = parking > 0 && money != null
          ? w('you save {price} for parking', {'price': money(parking)})
          : w('you need no parking');
      if (more < 0) {
        return Advice(
          'metro',
          w('The metro is {n} min quicker, and {park}.', {'n': -more, 'park': park}),
          travel: Travel.metro,
        );
      }
      if (more == 0) {
        return Advice('metro', w('The metro takes just as long, and {park}.', {'park': park}), travel: Travel.metro);
      }
      if (more <= 6 && more <= minutes(mine) * 0.4) {
        return Advice(
          'metro',
          w('The metro takes {n} min more, and {park}.', {'n': more, 'park': park}),
          travel: Travel.metro,
        );
      }
    }
    if (bike != null && !wet && !hot && !bad && mine - bike > 90) {
      return Advice(
        'bike',
        w('The bicycle is {n} min quicker.', {'n': minutes(mine) - minutes(bike)}),
        travel: Travel.bike,
      );
    }
    return null;
  }
  if (outside && mine > 8 * 60) {
    if (wet) {
      return metro == null
          ? Advice('rain', w('It will rain on the way. Take something against it.'))
          : Advice('rain', w('It will rain on the way. The metro keeps you dry.'), travel: Travel.metro);
    }
    if (hot && metro != null) {
      return Advice('heat', w('It is very hot outside. The metro is cooler.'), travel: Travel.metro);
    }
    if (bad) {
      return metro == null
          ? Advice('air', w('The air is bad now. The calm way is better for you.'), wish: YfWish.quiet)
          : Advice('air', w('The air is bad now. The metro is better for you.'), travel: Travel.metro);
    }
    if (now == Travel.walk && (weather?.uv ?? 0) >= 7) {
      return Advice('sun', w('The sun is strong now. There is a way with more shade.'), wish: YfWish.shade);
    }
  }
  if (now == Travel.walk && mine > 35 * 60 && metro != null && metro < mine * 0.65) {
    return Advice(
      'metro',
      w('The metro is {n} min quicker.', {'n': minutes(mine) - minutes(metro)}),
      travel: Travel.metro,
    );
  }
  return null;
}

typedef Money2 = String Function(double);

/// What was said today, so that it is not said again: the key and the day.
const _said = Setting<Map<String, Object?>>('advice.said', {});

/// The one line of a page of directions. First the hours of the target, then the wiser kind of travel.
final adviceProvider = FutureProvider.autoDispose.family<Advice?, TripKey>((ref, key) async {
  final v = ref.watch(tripProvider(key));
  final seconds = v.seconds;
  if (seconds == null || v.now.busy) return null;
  final trip = ref.read(tripProvider(key).notifier), amounts = ref.watch(amountsProvider);
  final leave = trip.leaving(seconds), arrive = leave + seconds.round();
  Advice? out;
  final place = v.to.about ?? (v.to.id == null ? null : await ref.watch(targetProvider((v.to.id!, v.to.at)).future));
  if (place != null && place.hours.isNotEmpty) out = await _hours(ref, v.to, place, leave, arrive, amounts);
  if (out == null) {
    // The others are needed for this. Until they are there nothing is said.
    if (v.found.values.any((f) => f.busy)) return null;
    WeatherHour? hour;
    if (!ref.read(settingsProvider.notifier).get(onlyOffline)) {
      try {
        final f = await ref.watch(weatherProvider(weatherAt(v.to.at)).future).timeout(const Duration(seconds: 4));
        hour = f.at(leave) ?? f.at(arrive);
      } on Object {
        hour = null; // the weather is only a help
      }
    }
    final money = ref.read(moneyProvider);
    out = wiser(
      v.travel,
      {
        for (final e in v.found.entries)
          if (e.value.seconds case final double s) e.key: s,
      },
      weather: hour,
      parking: ref.read(settingsProvider.notifier).get(parkingPrice),
      money: (x) => money.say(x, amounts),
    );
  }
  if (out == null || !ref.mounted) return null;
  final id = '${out.key} ${v.to.title}', day = Clock.unix ~/ 86400;
  final settings = ref.read(settingsProvider.notifier), said = settings.get(_said);
  if (said[id] == day && key.ask.hashCode != _page[id]) return null;
  _page[id] = key.ask.hashCode;
  settings.put(_said, {
    for (final e in said.entries)
      if (e.value == day) e.key: e.value,
    id: day,
  });
  return out;
});

/// Which page said it: there it stays.
final Map<String, int> _page = {};

Future<Advice?> _hours(Ref ref, Spot to, YfPlace p, int leave, int arrive, Amounts amounts) async {
  final YfAdvice a;
  try {
    a = YfHours.read(text: p.hours, lon: p.lon, lat: p.lat).advice(leave: leave, arrive: arrive);
  } on YfError {
    return null; // the text of the hours cannot be read
  }
  Spot? open;
  if (a.kind == YfAdviceKind.late_ || a.kind == YfAdviceKind.closed || a.kind == YfAdviceKind.early) {
    final index = await ref.read(areaOnlineProvider).best((p.lon, p.lat));
    final near = await index?.near(
      lon: p.lon,
      lat: p.lat,
      only: YfFilter(flags: const [], open: true, kinds: [p.kind]),
      within: 2000,
      most: 4,
      when: arrive + 600,
    );
    open = (near ?? const <YfNear>[])
        .where((n) => n.place.id != p.id && n.place.name.isNotEmpty)
        .map((n) => Spot.of(n.place))
        .firstOrNull;
  }
  return aboutHours(a, arrive, amounts, open: open);
}

/// Metres are not needed here, but the distance to the other place is said.
String howFar(Spot a, Spot b, Amounts m) => m.way(metresBetween(a.at, b.at));
