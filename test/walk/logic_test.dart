import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/steps.dart';
import 'package:yfgo/guide/look.dart';
import 'package:yfgo/walk/arrow_page.dart';
import 'package:yfgo/walk/rounds.dart';

void main() {
  const here = (77.2, 28.6);

  group('steps', () {
    test('are counted in the shaking of a walk, and not in a phone that lies or rides in a car', () {
      final dice = math.Random(4);
      for (final each in [0.45, 0.55, 0.7]) {
        final s = StepCount();
        for (var t = 0.0; t < 60; t += 0.02) {
          final a = 9.81 + 2.6 * math.sin(2 * math.pi * t / each) + dice.nextDouble() * 0.5;
          s.add(t, a * 0.3, a * 0.9, a * 0.31);
        }
        expect(s.count, closeTo(60 / each, 60 / each * 0.05), reason: '$each s');
      }
      final still = StepCount(), car = StepCount();
      for (var t = 0.0; t < 60; t += 0.02) {
        still.add(t, 0, 0, 9.81 + dice.nextDouble() * 0.1);
        car.add(t, 0, 0, 9.81 + 0.4 * math.sin(2 * math.pi * 11 * t));
      }
      expect(still.count, 0);
      expect(car.count, lessThan(5));
    });

    test('a walk in minutes, steps and songs', () {
      const m = 1500.0, s = 1200.0;
      expect(const OnFoot().long(m, s), '20 min');
      expect(const OnFoot(how: 'steps', step: 0.75).long(m, s), '2,000 steps');
      expect(const OnFoot(how: 'songs').long(m, s), '6 songs');
      expect(const OnFoot(how: 'songs').long(100, 80), 'less than a song');
      expect(const OnFoot(how: 'steps', step: 0.75).beside(m, s), '20 min, 1.5 km');
      expect(const OnFoot(how: 'steps').way(8), '11 steps');
    });
  });

  group('through the camera', () {
    const size = Size(400, 800);
    // The phone stands upright.
    const up = (0.0, 9.8, 0.0);

    test('the street ahead lies in the middle under the horizon, and nearer is lower', () {
      const l = Look(heading: 0, up: up);
      final a = l.project(here, goFrom(here, 0, 5), size)!, b = l.project(here, goFrom(here, 0, 40), size)!;
      expect(a.dx, closeTo(200, 1));
      expect(b.dx, closeTo(200, 1));
      expect(a.dy, greaterThan(b.dy));
      expect(b.dy, greaterThan(400));
      expect(l.project(here, goFrom(here, 180, 10), size), isNull, reason: 'behind');
    });

    test('right is right, and turning to it brings it to the middle, for any direction', () {
      final dice = math.Random(7);
      for (var i = 0; i < 200; i++) {
        final h = dice.nextDouble() * 360, side = dice.nextDouble() * 40 - 20;
        final to = goFrom(here, h + side, 10 + dice.nextDouble() * 60);
        final x = Look(heading: h, up: up).project(here, to, size)!.dx - 200;
        expect(x.sign, side.sign, reason: '$h $side');
        expect(Look(heading: h + side, up: up).project(here, to, size)!.dx, closeTo(200, 3));
      }
    });

    test('looking down brings the street up the screen, looking at the sky shows nothing', () {
      final to = goFrom(here, 0, 8);
      final level = const Look(heading: 0, up: up).project(here, to, size)!;
      final down = const Look(heading: 0, up: (0, 8.5, 4.9)).project(here, to, size)!;
      expect(down.dy, lessThan(level.dy));
      expect(const Look(heading: 0, up: (0, 0, 9.8)).project(here, to, size), isNull);
      // Held sideways, to either side, the screen turns with it.
      for (final x in [9.8, -9.8]) {
        final l = Look(heading: 0, up: (x, 0, 0)).sideways();
        final side = l.project(here, to, const Size(800, 400))!;
        expect(side.dx, closeTo(400, 1));
        expect(side.dy, greaterThan(200));
        expect(l.project(here, goFrom(here, 15, 8), const Size(800, 400))!.dx, greaterThan(420));
      }
    });
  });

  test('the arrow knocks quicker the better the direction is', () {
    expect(knockEvery(0), lessThan(0.5));
    expect(knockEvery(60), greaterThan(knockEvery(20)));
    expect(knockEvery(-60), knockEvery(60));
  });

  test('a ring goes through the start, and another seed is another ring', () {
    for (var seed = 0; seed < 40; seed++) {
      final l = Rounds.ring(here, 500, seed);
      final middle = goFrom(here, seed * 137.5, 500);
      for (final p in [here, ...l]) {
        expect(metresBetween(middle, p), closeTo(500, 3));
      }
      expect(metresBetween(l[1], Rounds.ring(here, 500, seed + 1)[1]), greaterThan(300));
    }
  });
}
