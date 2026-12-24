import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/hours.dart';
import 'package:yfgo/core/bridge/api/route.dart';
import 'package:yfgo/core/bridge/api/transit.dart';
import 'package:yfgo/core/garage.dart';
import 'package:yfgo/core/weather.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/directions/advice.dart';
import 'package:yfgo/directions/stops_view.dart';
import 'package:yfgo/directions/trip.dart';
import 'package:yfgo/directions/words.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/world/rides.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';

String answer(String name) => File('test/data/answers/$name').readAsStringSync();
int at(String iso) => DateTime.parse(iso).millisecondsSinceEpoch ~/ 1000;
const a = (77.2167, 28.6315), b = (77.2334, 28.6507);

void main() {
  const m = Amounts();

  group('Which way is wiser', () {
    test('a metro that takes a little more is told, with its reason', () {
      final x = wiser(Travel.car, {Travel.car: 20 * 60, Travel.metro: 23 * 60, Travel.walk: 80 * 60})!;
      expect(x.text, 'The metro takes 3 min more, and you need no parking.');
      expect(x.travel, Travel.metro);
    });
    test('a quicker metro and the price of parking', () {
      final x = wiser(
        Travel.car,
        {Travel.car: 30 * 60, Travel.metro: 21 * 60},
        parking: 40,
        money: (v) => '₹${v.round()}',
      )!;
      expect(x.text, 'The metro is 9 min quicker, and you save ₹40 for parking.');
    });
    test('nothing is said when it does not matter', () {
      expect(wiser(Travel.car, {Travel.car: 20 * 60, Travel.metro: 45 * 60, Travel.walk: 90 * 60}), isNull);
      expect(wiser(Travel.metro, {Travel.metro: 20 * 60, Travel.car: 45 * 60}), isNull);
    });
    test('a short drive is a walk, but not in the rain', () {
      final times = {Travel.car: 6 * 60.0, Travel.walk: 9 * 60.0};
      expect(wiser(Travel.car, times)!.travel, Travel.walk);
      expect(wiser(Travel.car, times, weather: const WeatherHour(when: 0, rain: 2)), isNull);
    });
    test('rain, heat, air and sun on foot', () {
      final times = {Travel.walk: 25 * 60.0, Travel.metro: 20 * 60.0};
      expect(wiser(Travel.walk, times, weather: const WeatherHour(when: 0, rain: 1))!.key, 'rain');
      expect(wiser(Travel.walk, times, weather: const WeatherHour(when: 0, feels: 41))!.key, 'heat');
      expect(wiser(Travel.walk, times, weather: const WeatherHour(when: 0, air: 140))!.key, 'air');
      expect(wiser(Travel.walk, times, weather: const WeatherHour(when: 0, uv: 9))!.wish, YfWish.shade);
      expect(wiser(Travel.walk, {Travel.walk: 300}, weather: const WeatherHour(when: 0, rain: 1)), isNull);
    });
  });

  test('the hours of the target are told', () {
    final day = DateTime(2026, 12, 24);
    int h(int x, int y) => DateTime(day.year, day.month, day.day, x, y).millisecondsSinceEpoch ~/ 1000;
    final late = aboutHours(YfAdvice(kind: YfAdviceKind.late_, at: h(17, 30), minutes: 0), h(17, 41), m)!;
    expect(late.text, 'Closes at ${m.hour(h(17, 30))}, you arrive at ${m.hour(h(17, 41))}.');
    expect(
      aboutHours(const YfAdvice(kind: YfAdviceKind.closed, minutes: 0), h(17, 41), m)!.text,
      'Closed when you arrive.',
    );
    expect(aboutHours(const YfAdvice(kind: YfAdviceKind.fine, minutes: 0), h(17, 41), m), isNull);
  });

  group('Transitous', () {
    test('a plan is read', () {
      final l = RideFinder.readPlan(jsonDecode(answer('api.transitous.org_api_v1_plan.json')));
      expect(l, hasLength(2));
      final r = l.first, ride = r.rides.single;
      expect(r.seconds, 1500);
      expect(r.price, 21);
      expect(r.currency, 'INR');
      expect(ride.live, isTrue);
      expect(ride.late, 120);
      expect(ride.stops.map((s) => s.name), ['Rajiv Chowk', 'New Delhi', 'Chandni Chowk']);
      expect(ride.stops.first.platform, '2');
      expect(ride.vehicle!.class_, YfClass.metro);
      expect(ride.vehicle!.colour, 0xFFC20E);
      expect(ride.news.single, contains('lift'));
      expect(r.walkMetres, 1240);
      expect(l.last.price, isNull, reason: 'no fare is told, so none is shown');
    });
    test('what the person cares for comes first', () {
      final l = RideFinder.readPlan(jsonDecode(answer('api.transitous.org_api_v1_plan.json')));
      expect(RideFinder.sorted(l, YfCare.time).first.walkMetres, 1240);
      expect(RideFinder.sorted(l, YfCare.walking).first.walkMetres, 0);
      expect(RideFinder.sorted(l.reversed.toList(), YfCare.price).first.price, 21);
    });
    test('a board has live and cancelled ones', () {
      final l = RideFinder.readBoard(jsonDecode(answer('api.transitous.org_api_v1_stoptimes.json')));
      expect(l.first.live, isTrue);
      expect(l.first.when - l.first.plan, 120);
      expect(l.last.cancelled, isTrue);
    });
    test('the question has what was chosen', () {
      final q = RideFinder.planUri(
        RideAsk(
          from: a,
          to: b,
          when: at('2026-12-24T10:00:00Z'),
          arriveBy: true,
          firstByBike: true,
          without: [YfClass.bus],
        ),
      ).queryParameters;
      expect(q['fromPlace'], '28.63150,77.21670');
      expect(q['time'], '2026-12-24T10:00:00Z');
      expect(q['arriveBy'], 'true');
      expect(q['preTransitModes'], 'WALK,BIKE');
      expect(q['transitModes'], allOf(contains('SUBWAY'), isNot(contains('BUS'))));
    });
  });

  test('the router is asked for what the person wants, and no more exact than 1 m', () {
    const truck = MyVehicle(id: 't', name: 'T', kind: YfVehicleKind.truck, height: 3.9, weight: 12);
    final u = WayFinder.routerUri(
      const WayAsk(
        stops: [(77.21671234567, 28.6315), (77.22, 28.64), b],
        silent: [false, true, false],
        by: YfBy.car,
        avoid: {'tolls', 'ferries'},
        blocked: [
          [(77.0, 28.0), (77.1, 28.0), (77.1, 28.1)],
        ],
      ),
      truck,
    );
    final q = jsonDecode(u.queryParameters['json']!) as Map;
    expect(q['costing'], 'truck');
    final o = (q['costing_options'] as Map)['truck'] as Map;
    expect(o['use_tolls'], 0);
    expect(o['use_ferry'], 0);
    expect(o['height'], 3.9);
    expect(o['weight'], 12);
    expect((q['locations'] as List)[0]['lon'], 77.21671);
    expect((q['locations'] as List)[1]['type'], 'through');
    expect(q['exclude_polygons'], hasLength(1));
    expect(q.containsKey('alternates'), isFalse, reason: 'it knows them only for two places');
  });

  test('a stop is put where the round is short when there are no streets', () {
    final l = roughOrder([
      for (final x in [0.0, 5, 1, 4, 2, 3]) (77 + x / 100, 28.0),
    ], List.filled(6, false));
    expect(l, [0, 2, 4, 5, 3, 1]);
  });

  test('a wish is only offered where it means something', () {
    expect(TripNow.wishFits(YfWish.shade, Travel.car), isFalse);
    expect(TripNow.wishFits(YfWish.lit, Travel.walk), isTrue);
  });

  test('names of reasons are complete', () {
    for (final y in YfWayWhy.values) {
      final x = _about(y);
      expect(wayName(x), isNotEmpty);
      expect(wayWhy(x, m), isNotEmpty);
    }
  });
  test('a trip keeps its things when one changes', () {
    const v = TripView(
      to: Spot(at: b, name: 'Red Fort', kind: 'sight', source: 'you'),
      stops: [TripStop(Spot(at: a, kind: 'place', source: 'you'))],
    );
    expect(v.copy(travel: Travel.walk).stops, hasLength(1));
    expect(delhi, a);
  });
}

YfWayAbout _about(YfWayWhy y) => YfWayAbout(
  by: YfBy.walk,
  wish: YfWish.fast,
  metres: 1000,
  seconds: 300,
  climb: 3,
  descent: 2,
  why: y,
  amount: 12,
  loud: 0,
  turns: 3,
  toll: false,
  tollMetres: 0,
  motorway: false,
  ferry: false,
  tunnel: false,
  unpavedMetres: 0,
  steps: false,
  signals: 0,
  litMetres: 0,
  unknownLightMetres: 0,
  unknownKerbs: 0,
  offStart: 0,
  offEnd: 0,
);
