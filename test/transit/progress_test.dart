import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/transit.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/transit/progress.dart';
import 'package:yfgo/world/rides.dart';

const _metro = YfRideVehicle(line: 'Yellow Line', long: '', class_: YfClass.metro, agency: '');

/// Stations in a line, so many metres apart, 90 seconds each.
RidePart vehicle(Point from, double bearing, int stops, int leave, {double apart = 1100, int each = 90}) {
  final l = [for (var i = 0; i < stops; i++) goFrom(from, bearing, i * apart)];
  return RidePart(
    by: YfBy.transit,
    leave: leave,
    arrive: leave + (stops - 1) * each,
    vehicle: _metro,
    line: l,
    stops: [
      for (var i = 0; i < stops; i++)
        RideStop(
          name: 'S$i',
          at: l[i],
          come: i == 0 ? 0 : leave + i * each - 20,
          go: i == stops - 1 ? 0 : leave + i * each,
        ),
    ],
  );
}

RidePart walk(Point a, Point b, int leave, int arrive) =>
    RidePart(by: YfBy.walk, leave: leave, arrive: arrive, metres: metresBetween(a, b), line: [a, b]);

/// Walk, five stops, a change, three stops, a walk.
Ride sample() {
  const home = (77.2, 28.6);
  final a = goFrom(home, 0, 300), one = vehicle(a, 90, 6, 1600), b = one.stops.last.at;
  final two = vehicle(goFrom(b, 0, 60), 0, 4, 1600 + 450 + 180), end = goFrom(two.stops.last.at, 90, 260);
  return Ride(
    parts: [
      walk(home, a, 1200, 1500),
      one,
      walk(b, two.stops.first.at, one.arrive, one.arrive + 60),
      two,
      walk(two.stops.last.at, end, two.arrive, two.arrive + 240),
    ],
    leave: 1200,
    arrive: two.arrive + 240,
    changes: 1,
  );
}

/// Where the traveller truly is at a second, when the first vehicle is [late] and drives at [pace] of its times.
Point truth(Ride r, double t, double late, double pace) {
  for (final p in r.parts) {
    final d = p.rides ? late : 0.0;
    double real(num x) => p.rides ? p.leave + d + (x - p.leave) * pace : x + late;
    if (p.rides) {
      if (t < real(p.leave)) return p.stops.first.at;
      for (var i = 1; i < p.stops.length; i++) {
        final from = real(p.stops[i - 1].go), to = real(p.stops[i].come);
        if (t <= to) {
          final k = ((t - from) / (to - from)).clamp(0.0, 1.0), a = p.stops[i - 1].at, b = p.stops[i].at;
          return (a.$1 + (b.$1 - a.$1) * k, a.$2 + (b.$2 - a.$2) * k);
        }
      }
      continue;
    }
    if (t < real(p.arrive)) {
      final k = ((t - real(p.leave)) / math.max(1, p.arrive - p.leave)).clamp(0.0, 1.0);
      final a = p.line.first, b = p.line.last;
      return (a.$1 + (b.$1 - a.$1) * k, a.$2 + (b.$2 - a.$2) * k);
    }
  }
  return r.parts.last.line.last;
}

void main() {
  test('by the clock alone it goes from part to part, and the stops count down', () {
    final r = sample(), p = Progress(r);
    final seen = <int>[], left = <int>[];
    for (var t = 1200.0; t < r.arrive + 400; t++) {
      p.tick(t);
      if (seen.isEmpty || seen.last != p.part) seen.add(p.part);
      if (p.now case final v? when v.rides) {
        final n = p.stopsLeft(v, t);
        if (left.isEmpty || left.last != n) left.add(n);
      }
    }
    expect(seen, [0, 1, 2, 3, 4, 5]);
    expect(left, [5, 4, 3, 2, 1, 0, 3, 2, 1, 0]);
  });

  test('"I am on it" moves all times that come', () {
    final r = sample(), p = Progress(r);
    p
      ..tick(1500)
      ..board(1700);
    expect(p.part, 1);
    expect(p.left(r.parts[1], 1700), r.parts[1].stops.last.come - r.parts[1].leave);
  });

  test('the wake is never late in 200 played rides, with tunnels, delays and bad positions', () {
    final dice = math.Random(12);
    for (var n = 0; n < 200; n++) {
      final r = sample(), p = Progress(r);
      final late = dice.nextDouble() * 240, pace = 0.97 + dice.nextDouble() * 0.5;
      final tunnel = dice.nextDouble() < 0.5, before = 60.0 + dice.nextInt(3) * 60;
      final woke = <int, double>{};
      double real(RidePart q, num x) => q.leave + late + (x - q.leave) * pace;
      for (var t = 1200.0; t < r.arrive + 900; t++) {
        final at = truth(r, t, late, pace);
        final under = r.parts
            .where((q) => q.rides)
            .any((q) => t > real(q, q.stops[1].come) && t < real(q, q.arrive) + 30);
        final sees = !(tunnel && under) && dice.nextDouble() > 0.2;
        final noise = goFrom(at, dice.nextDouble() * 360, dice.nextDouble() * 25);
        // Nobody can know that it left without a sign: in a tunnel from the start the person says it.
        final v = p.vehicle;
        if (tunnel && v != null && !p.aboard && (t - real(v, v.leave)).abs() < 1) p.board(t);
        p.tick(t, sees ? noise : null);
        if (p.now case final q? when q.rides && !woke.containsKey(p.part)) {
          if (p.wakes(t, before, sees ? noise : null)) woke[p.part] = t;
        }
      }
      for (final i in [1, 3]) {
        final end = real(r.parts[i], r.parts[i].stops.last.come);
        expect(woke[i], isNotNull, reason: 'ride $n part $i, late $late, pace $pace, tunnel $tunnel');
        expect(end - woke[i]!, greaterThan(math.min(before, 60) * 0.55), reason: 'ride $n part $i $late $pace $tunnel');
        expect(end - woke[i]!, lessThan(before + 300), reason: 'far too early in ride $n part $i $late $pace $tunnel');
      }
    }
  });

  test('a ride comes back whole from the disk', () {
    final r = sample(), b = Ride.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map);
    expect(b.parts.length, r.parts.length);
    expect(b.parts[1].stops.last.come, r.parts[1].stops.last.come);
    expect(b.parts[1].vehicle, _metro);
    expect(metresBetween(b.parts[4].line.last, r.parts[4].line.last), lessThan(0.2));
  });
}
