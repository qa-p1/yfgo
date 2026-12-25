import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/directions/directions.dart';
import 'package:yfgo/directions/trip.dart';
import 'package:yfgo/world/ways.dart';

import '../app.dart';

const gate = Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'sight', source: 'you');
const market = Spot(at: (77.2300, 28.6305), name: 'Bengali Market', kind: 'market', source: 'you');

void main() {
  testWidgets('all kinds of travel are there in 400 ms, and the line follows the finger', (tester) async {
    final box = await pumpApp(tester);
    box.read(settingsProvider.notifier).put(onlyOffline, true);
    const key = TripKey(900, DirectionsAsk(to: gate));
    await tester.runAsync(() async {
      final sub = box.listen(tripProvider(key), (_, _) {});
      final watch = Stopwatch()..start();
      TripView v() => box.read(tripProvider(key));
      while (Travel.values.any((t) => v().found[t]?.busy ?? true) && watch.elapsedMilliseconds < 5000) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final took = watch.elapsedMilliseconds;
      printOnFailure('$took ms');
      expect(took, lessThan(400));
      for (final t in [Travel.car, Travel.moto, Travel.bike, Travel.walk]) {
        expect(v().found[t]!.ways, isNotEmpty, reason: t.name);
      }
      expect(v().found[Travel.car]!.ways.length, greaterThan(1));
      expect(v().found[Travel.metro]!.failure, isNull, reason: 'the metro of the test region has times');

      // Pulling: the line goes by the finger, each new one in less than 60 ms.
      final trip = box.read(tripProvider(key).notifier);
      final way = v().way!;
      final (mid, _) = way.at(way.metres / 2);
      expect(trip.grab(mid), isTrue);
      var worst = 0;
      for (var i = 1; i <= 8; i++) {
        final finger = goFrom(mid, 90, i * 60.0);
        final w = Stopwatch()..start();
        await trip.pull(finger);
        if (w.elapsedMilliseconds > worst) worst = w.elapsedMilliseconds;
        expect(v().pulled, isNotNull);
        expect(v().pulled!.nearest(finger).$2, lessThan(90), reason: 'step $i');
      }
      expect(worst, lessThan(60));
      trip.letGo(goFrom(mid, 90, 480));
      while (v().now.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(v().stops.single.silent, isTrue);
      expect(v().way!.nearest(goFrom(mid, 90, 480)).$2, lessThan(90));
      trip.straighten();
      expect(v().stops, isEmpty);

      // Guidance is told about real stops and not about the bend.
      trip.addStop(market);
      while (v().now.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(trip.going()!.stops.single.title, 'Bengali Market');
      expect(v().way!.legs, hasLength(2));
      sub.close();
    });
  });

  testWidgets('to be there by a time, over midnight', (tester) async {
    final box = await pumpApp(tester);
    const key = TripKey(901, DirectionsAsk(to: gate));
    final night = DateTime(2026, 12, 25, 0, 5).millisecondsSinceEpoch ~/ 1000;
    Clock.now = () => DateTime(2026, 12, 24, 20);
    addTearDown(() => Clock.now = DateTime.now);
    await tester.runAsync(() async {
      final sub = box.listen(tripProvider(key), (_, _) {});
      final trip = box.read(tripProvider(key).notifier)..when(WhenGo(WhenKind.arrive, night));
      while (box.read(tripProvider(key)).now.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final s = box.read(tripProvider(key)).seconds!;
      expect(trip.leaving(s) + s.round(), night);
      expect(moment(trip.leaving(s)).day, 24);
      sub.close();
    });
  });

  testWidgets('without a position it asks for a start, and no error comes', (tester) async {
    final box = await pumpApp(tester, at: null);
    const key = TripKey(902, DirectionsAsk(to: gate));
    await tester.runAsync(() async {
      final sub = box.listen(tripProvider(key), (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(box.read(meProvider).at, isNull);
      expect(box.read(tripProvider(key)).now.failure!.code, 'no-start');
      box.read(tripProvider(key).notifier).from(market);
      while (box.read(tripProvider(key)).now.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(box.read(tripProvider(key)).way, isNotNull);
      sub.close();
    });
  });
}
