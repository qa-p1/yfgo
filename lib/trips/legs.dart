import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../world/regions.dart';
import '../world/rides.dart';
import '../world/ways.dart';
import 'plan.dart';
import 'trip.dart';

/// A question for one leg. [by] is what the person chose for it, empty for the best.
typedef LegAsk = ({Point from, Point to, String by, int when});

/// The way between two places of a day. On foot when that takes less than 22 minutes, else by metro or bus when that is not much slower than
/// a car, else by car. Kept as long as the app runs, so a change in one place asks for two ways and not for all.
final legProvider = FutureProvider.family<Leg, LegAsk>((ref, k) async {
  final stop = YfStop();
  ref.onDispose(stop.stop);
  final guess = guessLeg(k.from, k.to);
  final want = Travel.values.asNameMap()[k.by];
  Future<Leg?> street(Travel t) async {
    try {
      final l = await ref
          .read(wayFinderProvider)
          .find(WayAsk(stops: [k.from, k.to], by: byOf(ref, t), most: 1, when: k.when), stop);
      final x = l.firstOrNull;
      return x == null ? null : Leg(t, x.seconds, x.metres, line: x.line);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) rethrow;
      return null;
    }
  }

  Future<Leg?> ride() async {
    try {
      final f = ref.read(rideFinderProvider);
      final l = await f.find(f.ask(k.from, k.to, when: k.when), stop);
      final r = l.where((x) => x.rides.isNotEmpty).firstOrNull;
      if (r == null) return null;
      return Leg(
        Travel.metro,
        r.seconds.toDouble(),
        r.parts.fold(0, (s, p) => s + p.metres),
        line: [for (final p in r.parts) ...p.line],
      );
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) rethrow;
      return null;
    }
  }

  if (want != null) {
    final l = await (want == Travel.metro ? ride() : street(want));
    return l ?? Leg(want, guess.seconds, guess.metres, line: guess.line, sure: false);
  }
  final far = metresBetween(k.from, k.to);
  if (far < 40) return Leg(Travel.walk, far / 1.2, far, line: [k.from, k.to]);
  if (far < 2200) {
    final walk = await street(Travel.walk);
    if (walk != null && walk.seconds < 22 * 60) return walk;
  }
  final both = await Future.wait([street(Travel.car), if (far < 60000) ride()]);
  final car = both.first, metro = both.length > 1 ? both[1] : null;
  // Five minutes for finding the car and a place for it.
  if (metro != null && (car == null || metro.seconds < (car.seconds + 300) * 1.5)) return metro;
  return car ?? guess;
});

/// The seconds from each place to each other one, for finding the best order: from the streets of the device, else guessed.
Future<List<List<double>>> farAll(Ref ref, List<Point> l, YfStop stop) async {
  final guess = [
    for (final a in l) [for (final b in l) a == b ? 0.0 : guessLeg(a, b).seconds],
  ];
  final engine = await ref.read(engineProvider.future);
  final roads = engine.roads;
  if (roads == null || !l.every((p) => engine.covers(p, Part.routes))) return guess;
  try {
    final car = await roads.table(stops: l, by: YfBy.car, stop: stop);
    return [
      for (var i = 0; i < l.length; i++)
        [
          for (var j = 0; j < l.length; j++)
            // What is near is walked. By car there are always some minutes more.
            metresBetween(l[i], l[j]) < 1400 || !car[i * l.length + j].isFinite
                ? guess[i][j]
                : car[i * l.length + j] + 420,
        ],
    ];
  } on Object catch (e) {
    if (e is YfError && e.code == 'stopped') rethrow;
    return guess;
  }
}

/// What a page shows of a day.
class DayView {
  const DayView(this.stands, {this.busy = false, this.begin = 0, this.midnight = 0});
  final List<Stand> stands;

  /// Some ways are still looked for.
  final bool busy;
  final int begin, midnight;
  double get walked => stands.fold(0, (s, x) => s + (x.leg?.by == Travel.walk ? x.leg!.metres : 0));
  double get metres => stands.fold(0, (s, x) => s + (x.leg?.metres ?? 0));
}

/// A day of a trip with its ways and times, made again when something in it changes.
final dayProvider = Provider.autoDispose.family<DayView?, (String, int)>((ref, k) {
  final t = ref.watch(tripProvider(k.$1));
  if (t == null) return null;
  final l = ref.watch(tripStops(k.$1)).where((s) => s.day == k.$2).toList();
  final midnight = t.midnight(k.$2), begin = midnight + t.begins(k.$2) * 60;
  var busy = false;
  final legs = <Leg?>[];
  for (final (i, s) in l.indexed) {
    if (i == 0) {
      legs.add(null);
      continue;
    }
    // To the hour, so that small changes of the plan do not ask again.
    final when = begin + i * 5400;
    final a = ref.watch(legProvider((from: l[i - 1].spot.at, to: s.spot.at, by: s.by, when: when - when % 3600)));
    if (a.isLoading) busy = true;
    legs.add(a.value ?? guessLeg(l[i - 1].spot.at, s.spot.at));
  }
  return DayView(
    timesOf(l, legs, begin: begin, midnight: midnight),
    busy: busy,
    begin: begin,
    midnight: midnight,
  );
});

final dayActions = Provider<DayActions>(DayActions.new);

/// What yfgo does to a day when it is asked.
class DayActions {
  DayActions(this._ref);
  final Ref _ref;
  final _latest = Latest();

  /// Puts the places of a day in their best order. Gives how many seconds that saves, null when it was the best already.
  Future<double?> best(Trip t, int day) async {
    final l = _ref.read(tripStops(t.id)).where((s) => s.day == day).toList();
    if (l.length < 3) return null;
    final midnight = t.midnight(day), begin = midnight + t.begins(day) * 60;
    return _latest((stop) async {
      final far = await farAll(_ref, [l.first.spot.at, for (final s in l) s.spot.at], stop);
      final order = bestOrder(l, far, begin: begin, midnight: midnight);
      double sum(List<int> o) {
        var s = 0.0;
        for (var i = 1; i < o.length; i++) {
          s += far[o[i - 1] + 1][o[i] + 1];
        }
        return s;
      }

      final was = [for (var i = 0; i < l.length; i++) i];
      if ([for (final (i, x) in order.indexed) x == i].every((x) => x)) return null;
      await _ref.read(trips).order([for (final i in order) l[i]]);
      return sum(was) - sum(order);
    });
  }

  void stop() => _latest.stop();
}
