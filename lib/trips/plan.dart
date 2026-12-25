import 'dart:math' as math;

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/sky.dart';
import '../core/hours.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../map/kinds.dart';
import '../world/ways.dart';
import 'trip.dart';

/// How one gets from one place of a day to the next.
class Leg {
  const Leg(this.by, this.seconds, this.metres, {this.line = const [], this.sure = true});
  final Travel by;
  final double seconds, metres;
  final List<Point> line;

  /// False for a guess from the straight line, when no streets are known here.
  final bool sure;
}

/// A guess from the straight line: on foot when it is near, else by car or metro through a city.
Leg guessLeg(Point a, Point b) {
  final d = metresBetween(a, b);
  final walk = d * 1.3 / 1.25;
  if (walk < 22 * 60) return Leg(Travel.walk, walk, d * 1.3, line: [a, b], sure: false);
  // In a city 6.5 m/s and some minutes to get in and out. Far away roads are quicker.
  final m = d * 1.35;
  final speed = m < 20000 ? 6.5 : (m < 80000 ? 12.0 : 20.0);
  return Leg(Travel.car, 420 + m / speed, m, line: [a, b], sure: false);
}

/// A place of a day with its times.
class Stand {
  const Stand(this.stop, {this.leg, required this.come, required this.go, this.waits = 0, this.late = 0, this.open});
  final TripStop stop;

  /// The way there from the place before. Null when it is not known yet, and for the first place of a day without a start.
  final Leg? leg;

  /// Unix seconds.
  final int come, go;

  /// Seconds until the time that was set, and how much too late one comes for it.
  final int waits, late;

  /// Whether it is open for the whole stay. Null when the hours are not known.
  final bool? open;
}

/// Whether a place is open from [come] to [go]. Null when nobody knows.
bool? openThrough(String hours, Point at, int come, int go) {
  if (hours.isEmpty) return null;
  final a = OpenHours.at(hours, at.$1, at.$2, come);
  if (a == null || a.open == YfOpen.maybe) return null;
  if (a.open == YfOpen.no) return false;
  // Ten minutes before the end nobody minds.
  return a.until == null || a.until! >= go - 600;
}

/// The times of a day: one place after the other, with the ways between them. [begin] is when one sets out, in Unix seconds, and [midnight]
/// that of the day there.
List<Stand> timesOf(List<TripStop> l, List<Leg?> legs, {required int begin, required int midnight}) {
  final out = <Stand>[];
  var now = begin;
  for (final (i, s) in l.indexed) {
    final leg = i < legs.length ? legs[i] : null;
    var come = now + (leg?.seconds ?? 0).round();
    // To five minutes: nobody plans by the second.
    come = (come / 300).ceil() * 300;
    var waits = 0, late = 0;
    if (s.time case final t?) {
      final want = midnight + t * 60;
      if (want >= come) {
        waits = out.isEmpty && leg == null ? 0 : want - come;
        come = want;
      } else {
        late = come - want;
      }
    }
    final go = come + s.stay * 60;
    out.add(
      Stand(s, leg: leg, come: come, go: go, waits: waits, late: late, open: openThrough(s.hours, s.spot.at, come, go)),
    );
    now = go;
  }
  return out;
}

/// The best order of a day by the seconds between its places, where [far] has the start as 0 and the places after it. Being where it is closed
/// costs as much as two hours of travel, and so does being too late for a set time. What has a time keeps its place in the order.
List<int> bestOrder(List<TripStop> l, List<List<double>> far, {required int begin, required int midnight}) {
  double cost(List<int> o) {
    var now = begin.toDouble(), sum = 0.0, at = 0;
    for (final i in o) {
      final s = l[i], way = far[at][i + 1];
      sum += way;
      now += way;
      if (s.time case final t?) {
        final want = midnight + t * 60.0;
        if (now > want + 300) sum += 7200 + (now - want);
        if (now < want) sum += (want - now) * 0.25;
        now = math.max(now, want);
      }
      final go = now + s.stay * 60;
      if (openThrough(s.hours, s.spot.at, now.round(), go.round()) == false) sum += 7200;
      now = go;
      at = i + 1;
    }
    return sum;
  }

  var order = [for (var i = 0; i < l.length; i++) i], best = cost(order);
  // Small days are tried whole, so the answer is the best one there is.
  if (l.length <= 7) {
    void go(List<int> done, List<int> left) {
      if (left.isEmpty) {
        final c = cost(done);
        if (c < best - 1) {
          best = c;
          order = [...done];
        }
        return;
      }
      for (final x in left) {
        go(
          [...done, x],
          [
            for (final y in left)
              if (y != x) y,
          ],
        );
      }
    }

    go([], [...order]);
    return order;
  }
  for (var better = true; better;) {
    better = false;
    for (var i = 0; i < order.length; i++) {
      for (var j = 0; j < order.length; j++) {
        if (i == j) continue;
        final moved = [...order]
          ..insert(j, order[i])
          ..removeAt(j > i ? i : i + 1);
        final turned = [...order];
        if (i < j) turned.setRange(i, j + 1, order.sublist(i, j + 1).reversed);
        for (final o in [moved, turned]) {
          final c = cost(o);
          if (c < best - 1) {
            best = c;
            order = o;
            better = true;
          }
        }
      }
    }
  }
  return order;
}

/// What people like, with the kinds that belong to it.
const likes = <String, List<String>>{
  'sights': ['sight', 'monument', 'fort', 'ruins', 'fountain', 'artwork'],
  'museums': ['museum', 'gallery'],
  'nature': ['park', 'garden', 'nature_reserve', 'beach', 'waterfall', 'lake', 'zoo'],
  'views': ['viewpoint', 'peak'],
  'faith': ['temple', 'mosque', 'church', 'gurdwara', 'synagogue', 'worship'],
  'markets': ['market', 'mall', 'books'],
};
const _meals = ['restaurant', 'fast_food'], _rests = ['cafe', 'tea', 'ice_cream', 'sweets', 'bakery'];

/// All kinds that a day can be filled from.
List<String> kindsToFill(Set<String> liked) => [
  for (final l in likes.entries)
    if (liked.isEmpty || liked.contains(l.key)) ...l.value,
  ..._meals,
  ..._rests,
];

final _shop = RegExp(
  r'\b(parking|stores?|enterprises?|agenc(y|ies)|traders?|trading|suppl(y|ies|iers?)|pvt|private|limited|ltd|llc|inc|gmbh|srl|compan(y|ies)|corporation|industr(y|ies)|'
  r'services?|solutions?|technolog(y|ies)|wholesale(rs)?|electronics?|cinemas?|cineplex|multiplex|pvr|inox|framing|offices?|schools?|colleges?|'
  r'institutes?|academy|clinic|hospital|society|apartments?|depot|toilets?|entry gate|exit)\b',
  caseSensitive: false,
);

/// Whether somebody on a journey would thank for this proposal. Lists of places hold many shops that call themselves a market and
/// offices that call themselves a museum. What many read about is right, and so is what volunteers put on the map. An entry of a
/// list of businesses has to say in its name what it is.
bool worthGoing(String name, String kind, {required double known, required bool mapped}) {
  if (known >= 0.12) return true;
  if (name.length < 3 || _shop.hasMatch(name)) return false;
  // "Food" and "Restaurant" are no names.
  final bare = name.trim().toLowerCase();
  if (bare == 'food' || Kinds.of(kind).words.values.any((l) => (l! as List).contains(bare))) return false;
  if (mapped || _meals.contains(kind) || _rests.contains(kind)) return true;
  final group = likes.values.where((l) => l.contains(kind)).firstOrNull ?? [kind];
  final low = name.toLowerCase();
  bool says(String k) =>
      Kinds.of(k).words.values
          .any((l) => (l! as List).any((w) => (w as String).length > 2 && low.contains(w.toLowerCase())));
  return group.any(says);
}

/// Somewhere that a day may go to.
class Maybe {
  const Maybe(this.spot, {this.known = 0, this.hours = ''});
  final Spot spot;

  /// 0 to 1.
  final double known;
  final String hours;
}

/// A place that was put into a day by [fillDay].
class Filled {
  const Filled(this.spot, this.stay, this.come);
  final Spot spot;
  final int stay, come;
}

/// Proposes a day that is really possible: everything is open from the moment one comes until one goes, there is food at noon and in the evening
/// and a rest in the afternoon, what lies outside is seen in the light, and one is back at [end].
///
/// It begins at [from] at the moment [begin]. Places in [taken] are in the plan already.
List<Filled> fillDay(
  List<Maybe> all, {
  required Point from,
  required int begin,
  required int end,
  required int midnight,
  List<Spot> taken = const [],
  Leg Function(Point a, Point b) leg = guessLeg,
  Point? back,
  int most = 9,
}) {
  final home = back ?? from, out = <Filled>[], left = [...all];
  // A park and the memorial in it have one name, and one goes there once.
  bool near(Spot a, Spot b) {
    final far = metresBetween(a.at, b.at);
    return a.same(b) || far < 60 || (far < 1500 && a.name.isNotEmpty && a.name.toLowerCase() == b.name.toLowerCase());
  }

  left.removeWhere((m) => taken.any((t) => near(t, m.spot)));
  bool light(int when) => yfSun(lon: from.$1, lat: from.$2, when: when).height > -1;
  bool outside(String k) =>
      likes['nature']!.contains(k) ||
      likes['views']!.contains(k) ||
      const {'ruins', 'fort', 'monument', 'market'}.contains(k);
  var at = from, now = begin, tired = 0;
  final eaten = <String>{
    for (final t in taken)
      if (_meals.contains(t.kind)) 'before',
  };
  var rested = begin;
  while (out.length < most) {
    final hour = (now - midnight) / 3600;
    final meal = hour >= 12.2 && hour < 14.8 && !eaten.contains('noon')
        ? 'noon'
        : (hour >= 18.8 && hour < 21.5 && !eaten.contains('evening') ? 'evening' : '');
    final rest = meal.isEmpty && hour >= 15 && hour < 18 && now - rested > 3 * 3600 && !eaten.contains('tea');
    // One place is kept for the evening meal, so that a full day does not end hungry.
    if (meal.isEmpty &&
        hour < 18.8 &&
        end - midnight > 20 * 3600 &&
        !eaten.contains('evening') &&
        out.length >= most - 1) {
      now += 900;
      continue;
    }
    final kinds = meal.isNotEmpty ? _meals : (rest ? _rests : null);
    (double, Maybe, int, int)? best;
    for (final m in left) {
      final k = m.spot.kind;
      if (kinds != null ? !kinds.contains(k) : (_meals.contains(k) || _rests.contains(k))) continue;
      final l = leg(at, m.spot.at);
      final come = ((now + l.seconds) / 300).ceil() * 300;
      final stay = stayOf(k), go = come + stay * 60;
      if (go + leg(m.spot.at, home).seconds > end) continue;
      final open = openThrough(m.hours, m.spot.at, come, go);
      if (open == false) continue;
      if (outside(k) && !(light(come) && light(go))) continue;
      final minutes = l.seconds / 60;
      if (kinds != null && minutes > 20) continue;
      var score = m.known * 1.6 - minutes / 32;
      // Nobody should stand before a closed museum because nobody knew.
      if (open == null && !outside(k)) score -= 0.35;
      // Not three temples in a row.
      score -= 0.3 * out.where((f) => f.spot.kind == k).length;
      if (likes['views']!.contains(k)) {
        final sun = yfSun(lon: from.$1, lat: from.$2, when: go).height;
        if (sun > -1 && sun < 9) score += 0.7;
      }
      // After two long walks something quiet.
      if (tired >= 2 && l.by == Travel.walk && minutes > 12) score -= 0.4;
      if (best == null || score > best.$1) best = (score, m, come, go);
    }
    if (best == null || (kinds == null && best.$1 < -0.6)) {
      // Nothing to eat or to rest near: the day goes on without it.
      if (meal.isNotEmpty) {
        eaten.add(meal);
        continue;
      }
      if (rest) {
        eaten.add('tea');
        continue;
      }
      // Too early for the evening meal: a walk of a quarter of an hour, then look again.
      if (hour < 18.8 && end - midnight > 20 * 3600 && now + 900 < end) {
        now += 900;
        continue;
      }
      break;
    }
    final (_, m, come, go) = best;
    final l = leg(at, m.spot.at);
    tired = l.by == Travel.walk && l.seconds > 600 ? tired + 1 : 0;
    if (meal.isNotEmpty) eaten.add(meal);
    if (rest) eaten.add('tea');
    if (kinds != null) rested = go;
    out.add(Filled(m.spot, stayOf(m.spot.kind), come));
    left.removeWhere((x) => near(x.spot, m.spot));
    at = m.spot.at;
    now = go;
  }
  return out;
}
