import 'dart:math' as math;

import 'clock.dart';
import 'db/db.dart';
import 'point.dart';
import 'spot.dart';

/// One time that the person went somewhere.
class Went {
  const Went(this.to, this.when, {this.from, this.by = ''});
  final Spot to;
  final int when;
  final Point? from;
  final String by;

  static Went? of(Row r) {
    if (r['is'] != 'trip' || r['to'] is! Map || r['when'] is! num) return null;
    final f = r['from'] as List?;
    return Went(
      Spot.fromJson((r['to']! as Map).cast()),
      (r['when']! as num).toInt(),
      from: f == null || f.length < 2 ? null : ((f[0] as num).toDouble(), (f[1] as num).toDouble()),
      by: r['by'] as String? ?? '',
    );
  }
}

/// Where the person goes next, with how sure that is (0 to 1).
class Next {
  const Next(this.to, this.sure, {this.by = '', this.times = 0, this.role = ''});
  final Spot to;
  final double sure;

  /// How they mostly went there.
  final String by;

  /// How often they went there at about this hour.
  final int times;

  /// `home` or `work`.
  final String role;

  /// Sure enough for a card that nobody asked for. A chip needs less.
  bool get card => sure >= 0.62 && times >= 3;
}

/// The hours that the person gave to a place of theirs: school from 8 to 14 on weekdays.
class Usual {
  const Usual(this.spot, this.from, this.to, {this.days = const [], this.role = ''});

  /// From a row of `Table.places`, null when it has no hours.
  static Usual? of(Spot spot, Map<String, Object?> body) {
    final a = body['from'], b = body['to'];
    if (a is! num || b is! num) return null;
    final days = (body['days'] as List?)?.whereType<num>().map((d) => d.toInt()).toList() ?? const <int>[];
    return Usual(spot, a.toInt(), b.toInt(), days: days, role: body['role'] as String? ?? '');
  }

  final Spot spot;

  /// Minutes of the day.
  final int from, to;

  /// 1 is Monday. Empty: every day.
  final List<int> days;
  final String role;

  bool _on(int weekday) => days.isEmpty || days.contains(weekday);

  /// It is time to go there: from 75 minutes before until a quarter after.
  bool starts(DateTime now) {
    final d = from - (now.hour * 60 + now.minute);
    // Something that begins just after midnight belongs to the next day.
    final next = d < -720;
    final left = next ? d + 1440 : d;
    return left <= 75 && left >= -15 && _on(next ? now.weekday % 7 + 1 : now.weekday);
  }

  /// It just ended: from 10 minutes before until an hour after.
  bool ends(DateTime now) {
    final d = now.hour * 60 + now.minute - to, since = d < -720 ? d + 1440 : d;
    final before = d < -720 || (to < from);
    return since >= -10 && since <= 60 && _on(before ? (now.weekday + 5) % 7 + 1 : now.weekday);
  }
}

/// How much a trip of the past says about this moment: the same hour, the same kind of day, from about here, and not long ago.
double _says(Went t, DateTime now, Point? at) {
  final d = moment(t.when), hours = (d.hour + d.minute / 60) - (now.hour + now.minute / 60);
  final off = ((hours + 36) % 24 - 12).abs();
  final near = math.exp(-math.pow(off / 1.1, 2));
  final ends = d.weekday > 5 == now.weekday > 5;
  final day = d.weekday == now.weekday ? 1.0 : (ends ? 0.62 : 0.12);
  final ago = math.max(0, now.millisecondsSinceEpoch / 1000 - t.when) / 86400;
  final here = at == null || t.from == null ? 0.6 : (metresBetween(at, t.from!) < 700 ? 1.0 : 0.22);
  return near * day * here * math.exp(-ago / 30);
}

/// Guesses the next place from the trips of the person. [never] are places that they deleted or do not want to see, by
/// [keyOf]. Null when nothing is likely enough to be shown first.
Next? guessNext(
  List<Went> trips, {
  required DateTime now,
  Point? at,
  Spot? home,
  Spot? work,
  Set<String> never = const {},
  List<Usual> usual = const [],
}) {
  bool away(Spot s) => at == null || metresBetween(at, s.at) > 350;
  final sums = <String, double>{},
      places = <String, Spot>{},
      hits = <String, int>{},
      kinds = <String, Map<String, int>>{};
  var all = 0.0;
  for (final t in trips) {
    final s = _says(t, now, at);
    if (s < 0.002) continue;
    all += s;
    // A place is the same within 120 m, whatever it was called.
    final key = places.entries.where((e) => metresBetween(e.value.at, t.to.at) < 120).firstOrNull?.key ?? keyOf(t.to);
    places[key] = t.to;
    sums[key] = (sums[key] ?? 0) + s;
    if (s > 0.12) hits[key] = (hits[key] ?? 0) + 1;
    if (t.by.isNotEmpty) (kinds[key] ??= {}).update(t.by, (n) => n + 1, ifAbsent: () => 1);
  }
  String roleOf(Spot s) => home != null && metresBetween(home.at, s.at) < 150
      ? 'home'
      : (work != null && metresBetween(work.at, s.at) < 150 ? 'work' : '');
  Next? best;
  for (final e in sums.entries) {
    final to = places[e.key]!;
    if (!away(to) || never.contains(keyOf(to))) continue;
    // Few trips are no habit: a little doubt is always added.
    final sure = e.value / (all + 0.55);
    if (best == null || sure > best.sure) {
      final by = kinds[e.key]?.entries.reduce((a, b) => b.value > a.value ? b : a).key ?? '';
      final role = roleOf(to);
      best = Next(
        role == 'home' ? home! : (role == 'work' ? work! : to),
        sure,
        by: by,
        times: hits[e.key] ?? 0,
        role: role,
      );
    }
  }
  if (best != null && best.card) return best;
  // What the person said themselves: the way to a place before its hours, and the way home after them.
  for (final u in usual) {
    if (away(u.spot) && !never.contains(keyOf(u.spot)) && u.starts(now)) {
      return Next(u.spot, 0.8, by: kinds[keyOf(u.spot)]?.keys.first ?? '', times: 3, role: u.role);
    }
  }
  for (final u in usual) {
    if (home != null && u.role != 'home' && !away(u.spot) && away(home) && u.ends(now)) {
      return Next(home, 0.8, times: 3, role: 'home');
    }
  }
  if (best != null && best.sure >= 0.4) return best;
  // Without a habit the first chip is the way home, or to work on a weekday morning at home.
  if (home != null && away(home) && !never.contains(keyOf(home))) return Next(home, 0.3, role: 'home');
  if (work != null && away(work) && now.weekday < 6 && now.hour >= 6 && now.hour < 11 && !never.contains(keyOf(work))) {
    return Next(work, 0.3, role: 'work');
  }
  return null;
}

/// A place to within about 100 m, for the list of those that are never guessed.
String keyOf(Spot s) => '${(s.at.$1 * 1000).round()},${(s.at.$2 * 1000).round()}';
