import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/next.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/spot.dart';

const home = Spot(at: (77.200, 28.600), name: 'Home'), work = Spot(at: (77.250, 28.630), name: 'Office');
const gym = Spot(at: (77.210, 28.610), name: 'Gym'), mum = Spot(at: (77.300, 28.500), name: 'Mum');
const cafe = Spot(at: (77.252, 28.6335), name: 'Cafe');

/// A life: work on weekdays at nine, lunch at one on some days, home at six, the gym on Tuesday and Thursday evening, mum on
/// Sunday. With some disorder.
List<Went> weeks(int n, math.Random dice, DateTime from) {
  final out = <Went>[];
  void go(DateTime day, double hour, Spot to, Spot start) {
    if (dice.nextDouble() < 0.12) return; // some days are different
    final t = day.add(Duration(minutes: (hour * 60 + dice.nextDouble() * 50 - 25).round()));
    out.add(Went(to, t.millisecondsSinceEpoch ~/ 1000, from: start.at, by: to == gym ? 'walk' : 'car'));
  }

  for (var i = 0; i < n * 7; i++) {
    final d = DateTime(from.year, from.month, from.day + i);
    if (d.weekday < 6) {
      go(d, 8.8, work, home);
      if (dice.nextBool()) go(d, 13, cafe, work);
      go(d, 18, home, work);
      if (d.weekday == 2 || d.weekday == 4) go(d, 19.5, gym, home);
    } else if (d.weekday == 7) {
      go(d, 11.5, mum, home);
      go(d, 17, home, mum);
    }
    if (dice.nextDouble() < 0.2) {
      final p = goFrom(home.at, dice.nextDouble() * 360, 3000 + dice.nextDouble() * 5000);
      go(d, 10 + dice.nextDouble() * 11, Spot(at: p, name: 'Somewhere'), home);
    }
  }
  return out;
}

void main() {
  final monday = DateTime(2026, 11, 2);
  Next? ask(List<Went> t, DateTime now, Spot at, {Set<String> never = const {}}) =>
      guessNext(t, now: now, at: at.at, home: home, work: work, never: never);

  test('after three weeks it is right in eight of ten', () {
    var right = 0, all = 0;
    for (var seed = 0; seed < 25; seed++) {
      final t = weeks(3, math.Random(seed), monday), next = monday.add(const Duration(days: 21));
      for (final (day, hour, at, to) in [
        (0, 8.7, home, work),
        (0, 17.9, work, home),
        (1, 8.9, home, work),
        (1, 18.2, work, home),
        (1, 19.4, home, gym), //
        (2, 9.0, home, work), (2, 18.0, work, home), (3, 19.6, home, gym), (4, 17.7, work, home), (6, 11.4, home, mum),
      ]) {
        final now = next.add(Duration(days: day, minutes: (hour * 60).round()));
        all++;
        if (ask(t, now, at)?.to.name == to.name) right++;
      }
    }
    expect(right / all, greaterThan(0.8), reason: '$right of $all');
  });

  test('a card only for a habit, never for one trip', () {
    final t = weeks(3, math.Random(1), monday);
    final five = monday.add(const Duration(days: 21, hours: 18));
    expect(ask(t, five, work)!.card, isTrue);
    expect(ask(t, five, work)!.role, 'home');
    expect(ask(t, five, work)!.by, 'car');
    final once = [Went(mum, five.subtract(const Duration(days: 7)).millisecondsSinceEpoch ~/ 1000, from: work.at)];
    expect(ask(once, five, work)!.card, isFalse);
  });

  test('never a place that was deleted, and never where one is', () {
    final t = weeks(3, math.Random(3), monday), sunday = monday.add(const Duration(days: 27, hours: 11, minutes: 30));
    expect(ask(t, sunday, home)!.to.name, 'Mum');
    expect(ask(t, sunday, home, never: {keyOf(mum)})?.to.name, isNot('Mum'));
    for (final s in [home, work, gym, mum]) {
      for (var h = 0; h < 24; h++) {
        expect(ask(t, monday.add(Duration(days: 22, hours: h)), s)?.to.name, isNot(s.name));
      }
    }
  });

  test('without any trip: home when away, work on a weekday morning at home, else nothing', () {
    expect(ask([], DateTime(2026, 11, 3, 15), cafe)!.role, 'home');
    expect(ask([], DateTime(2026, 11, 3, 8), home)!.role, 'work');
    expect(ask([], DateTime(2026, 11, 7, 8), home), isNull);
    expect(guessNext([], now: DateTime(2026), at: null), isNull);
  });

  test('ten thousand trips are thought through in a blink', () {
    final t = weeks(700, math.Random(5), DateTime(2013));
    final w = Stopwatch()..start();
    ask(t, DateTime(2026, 11, 3, 18), work);
    expect(w.elapsedMilliseconds, lessThan(60));
  });

  test('hours that the person gave bring the way there before, and the way home after', () {
    const school = Usual(mum, 8 * 60, 14 * 60, days: [1, 2, 3, 4, 5]);
    Next? at(int day, int hour, int minute, Spot here) => guessNext(
      const [],
      now: monday.add(Duration(days: day, hours: hour, minutes: minute)),
      at: here.at,
      home: home,
      usual: const [school],
    );
    expect(at(0, 7, 30, home)?.to.name, 'Mum');
    expect(at(0, 7, 30, home)!.card, isTrue);
    expect(at(5, 7, 30, home), isNull); // Saturday
    expect(at(0, 10, 0, home), isNull);
    expect(at(0, 14, 5, mum)?.role, 'home');
    expect(at(0, 14, 5, mum)!.card, isTrue);
    // A shift over midnight, from 22 to 6 on Monday night.
    const night = Usual(work, 22 * 60, 6 * 60, days: [1]);
    Next? late(int day, int hour, Spot here) => guessNext(
      const [],
      now: monday.add(Duration(days: day, hours: hour)),
      at: here.at,
      home: home,
      usual: const [night],
    );
    expect(late(0, 21, home)?.to.name, 'Office');
    expect(late(1, 6, work)!.card, isTrue);
    expect(late(1, 21, home), isNull);
  });
}
