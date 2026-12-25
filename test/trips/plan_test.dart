import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/db/db.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/map/kinds.dart';
import 'package:yfgo/trips/plan.dart';
import 'package:yfgo/trips/trip.dart';

import '../app.dart';

// Friday 25 December 2026, midnight in Delhi.
const midnight = 1798137000;
int clock(double hour) => midnight + (hour * 3600).round();

Spot spot(String name, String kind, double east, double north) =>
    Spot(at: (77.2167 + east / 97.6, 28.6315 + north / 111.2), name: name, kind: kind, source: 'you');
TripStop stop(Spot s, {int? stay, int? time, String hours = ''}) =>
    TripStop(Row(s.name, {'spot': s.toJson(), 'stay': ?stay, 'time': ?time, if (hours.isNotEmpty) 'hours': hours}));

void main() {
  setUpAll(() => Core.open(library: coreLibrary));

  final fort = spot('Fort', 'fort', 0.8, 0), tea = spot('Tea', 'tea', 0.9, 0.1), far = spot('Museum', 'museum', 8, 5);

  test('the times of a day follow each other, wait for what has a time, and say what is closed', () {
    final l = [
      stop(fort, stay: 60, hours: 'Mo-Su 09:00-17:00'),
      stop(tea, stay: 30, time: 12 * 60),
      stop(far, stay: 90, hours: 'Mo-Su 10:00-13:30'),
    ];
    final v = timesOf(
      l,
      [null, guessLeg(fort.at, tea.at), guessLeg(tea.at, far.at)],
      begin: clock(9.5),
      midnight: midnight,
    );
    expect(v[0].come, clock(9.5));
    expect(v[0].go, clock(10.5));
    expect(v[0].open, isTrue);
    expect(v[1].come, clock(12));
    expect(v[1].waits, greaterThan(3600));
    expect(v[1].open, isNull); // nobody knows the hours
    expect(v[2].come, greaterThan(clock(12.5)));
    expect(v[2].open, isFalse); // closes before the stay is over
    // Too late for a set time is said, not hidden.
    final w = timesOf(
      [stop(fort, stay: 180), stop(tea, time: 11 * 60)],
      [null, guessLeg(fort.at, tea.at)],
      begin: clock(9.5),
      midnight: midnight,
    );
    expect(w[1].late, greaterThan(5400));
  });

  test('the best order goes round once, and to the museum before it closes', () {
    final a = spot('A', 'sight', 2, 0), b = spot('B', 'sight', 5, 0), c = spot('C', 'sight', 8, 0);
    List<List<double>> far(List<Spot> l) => [
      for (final x in [l.first, ...l])
        [
          for (final y in [l.first, ...l]) guessLeg(x.at, y.at).seconds,
        ],
    ];
    final l = [a, c, b];
    expect(bestOrder([for (final s in l) stop(s)], far(l), begin: clock(9.5), midnight: midnight), [0, 2, 1]);
    // B is open only early.
    final early = [stop(a, stay: 120), stop(c, stay: 120), stop(b, stay: 30, hours: 'Mo-Su 09:00-10:30')];
    expect(bestOrder(early, far(l), begin: clock(9.5), midnight: midnight).first, 2);
    // Twelve places on a line in disorder come into order quickly.
    final many = [
      for (final i in [0, 7, 3, 11, 5, 1, 9, 2, 10, 4, 8, 6]) spot('S$i', 'sight', i * 3.0, 0),
    ];
    final t = Stopwatch()..start();
    final o = bestOrder([for (final s in many) stop(s, stay: 5)], far(many), begin: clock(9.5), midnight: midnight);
    expect([for (final i in o) many[i].name], [for (var i = 0; i < 12; i++) 'S$i']);
    expect(t.elapsedMilliseconds, lessThan(1500));
  });

  test('trips-2: a day that is proposed is possible: open on arrival, food at noon, light outside, back in time', () {
    final all = [
      for (var i = 0; i < 6; i++) Maybe(spot('Sight $i', 'sight', i * 0.9, (i % 3) * 0.7), known: 0.5 + i * 0.05),
      Maybe(spot('Museum', 'museum', 1.5, 1), known: 0.9, hours: 'Tu-Su 10:00-17:00'),
      Maybe(spot('Closed museum', 'museum', 1.2, 0.5), known: 1, hours: 'Mo-Th 10:00-17:00'),
      Maybe(spot('Garden', 'garden', 2, 1.2), known: 0.7),
      Maybe(spot('Hill', 'viewpoint', 2.4, 0.8), known: 0.6),
      for (var i = 0; i < 5; i++)
        Maybe(spot('Food $i', 'restaurant', i * 1.0, 0.4), known: 0.3, hours: 'Mo-Su 11:00-23:00'),
      for (var i = 0; i < 4; i++) Maybe(spot('Cafe $i', 'cafe', i * 1.1, 0.8), known: 0.2, hours: 'Mo-Su 08:00-22:00'),
      Maybe(spot('Very far', 'fort', 70, 10), known: 1),
    ];
    final end = clock(21.5);
    final day = fillDay(all, from: delhi, begin: clock(9.5), end: end, midnight: midnight);
    expect(day.length, greaterThanOrEqualTo(5));
    expect(day.map((f) => f.spot.name), isNot(contains('Closed museum')));
    expect(day.map((f) => f.spot.name), isNot(contains('Very far')));
    var at = delhi, now = clock(9.5);
    for (final f in day) {
      final m = all.firstWhere((x) => x.spot.same(f.spot));
      expect(f.come, greaterThanOrEqualTo(now + guessLeg(at, f.spot.at).seconds.floor()), reason: f.spot.name);
      now = f.come + f.stay * 60;
      expect(openThrough(m.hours, f.spot.at, f.come, now), isNot(isFalse), reason: f.spot.name);
      if (const {'garden', 'viewpoint'}.contains(f.spot.kind))
        expect(now, lessThan(clock(17.7)), reason: 'in the light');
      at = f.spot.at;
    }
    expect(now + guessLeg(at, delhi).seconds, lessThanOrEqualTo(end));
    final noon = day.where((f) => f.spot.kind == 'restaurant' && f.come < clock(15));
    expect(noon.length, 1);
    expect(day.where((f) => f.spot.kind == 'restaurant').length, 2);
    // What is in the plan is not proposed again, and nothing at all is fine too.
    expect(
      fillDay(
        all,
        from: delhi,
        begin: clock(9.5),
        end: end,
        midnight: midnight,
        taken: [day.first.spot],
      ).any((f) => f.spot.same(day.first.spot)),
      isFalse,
    );
    expect(fillDay(const [], from: delhi, begin: clock(9.5), end: end, midnight: midnight), isEmpty);
  });

  test('no shop and no parking is proposed as a sight', () {
    Kinds.read(File('assets/kinds.json').readAsStringSync());
    bool go(String name, String kind, {double known = 0.05, bool mapped = false}) =>
        worthGoing(name, kind, known: known, mapped: mapped);
    for (final (n, k) in const [
      ('CBD Enterprises', 'market'),
      ('Swastik Store', 'market'),
      ('Chandni Chowk Car Parking', 'park'),
      ('Herbalife', 'market'),
      ('PVR Rivoli', 'museum'),
      ('Jindal Poly Films Ltd.', 'museum'),
      ('Kanha_ka_diwana_', 'worship'),
      ('Food', 'restaurant'),
      ('restaurant', 'restaurant'),
    ]) {
      expect(go(n, k), isFalse, reason: n);
    }
    for (final (n, k) in const [
      ('Kinari Bazaar', 'market'),
      ('Birla Mandir Temple', 'worship'),
      ('National Gallery of Modern Art', 'gallery'),
      ('Nehru Park', 'park'),
      ('Karim', 'restaurant'),
    ]) {
      expect(go(n, k), isTrue, reason: n);
    }
    expect(go('Purana Qila', 'sight', known: 0.55), isTrue);
    expect(go('Ghata Masjid', 'ruins', known: 0, mapped: true), isTrue);
    expect(go('Entry gate for the tomb', 'sight', known: 0, mapped: true), isFalse);
  });

  test('a trip knows its days in the time of its place', () {
    final t = Trip(
      Row('t', {
        'is': 'trip',
        'name': 'Delhi',
        'where': fort.toJson(),
        'first': DateTime.utc(2026, 12, 25).millisecondsSinceEpoch ~/ 86400000,
        'days': 2,
      }),
    );
    expect(t.midnight(0), midnight);
    expect(t.midnight(1), midnight + 86400);
    expect(dayName(t.first), 'Fri 25 Dec');
  });
}
