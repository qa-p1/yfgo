import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/learn.dart';
import '../core/point.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import '../world/tales.dart';
import '../world/ways.dart';

final roundsProvider = Provider<Rounds>(Rounds.new);

/// Rounds that start and end here: on the device where streets are, else with the open router.
class Rounds {
  Rounds(this.ref);
  final Ref ref;

  Future<Way> make(Point from, double seconds, YfBy by, YfWish wish, int seed, YfStop stop) async {
    var e = await ref.read(engineProvider.future);
    if (!e.covers(from, Part.routes)) {
      final came = await ref
          .read(areaOnlineProvider)
          .roads([from])
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
      if (came) e = await ref.read(engineProvider.future);
    }
    AppFailure? why;
    if (e.roads != null && e.covers(from, Part.routes)) {
      try {
        return Way(
          await e.roads!.round(
            from: from,
            seconds: seconds,
            by: by,
            wish: wish,
            when: Clock.unix,
            seed: seed,
            visited: [
              if (wish == YfWish.newStreets)
                for (final l in await ref.read(learnProvider).trodden()) Float64List.fromList(l),
            ],
            stop: stop,
          ),
        );
      } on YfError catch (x) {
        why = AppFailure.of(x);
        if (why.stopped || why.code == 'nothing') throw why;
      }
    }
    return _far(from, seconds, by, wish, seed, why);
  }

  /// Three points on a ring, joined by the open router. The ring is made larger or smaller once, by the time that came out.
  Future<Way> _far(Point from, double seconds, YfBy by, YfWish wish, int seed, AppFailure? why) async {
    final speed = by == YfBy.walk ? 1.28 : 4.2;
    var r = seconds * speed / 1.3 / 6.283;
    late Way way;
    for (var i = 0; i < 2; i++) {
      final l = await ref
          .read(wayFinderProvider)
          .far(
            WayAsk(
              stops: [from, ...ring(from, r, seed), from],
              silent: const [false, true, true, true, false],
              by: by,
              wish: wish == YfWish.newStreets ? YfWish.quiet : wish,
              most: 1,
            ),
            why,
          );
      way = l.first;
      final k = seconds / way.seconds;
      if (k > 0.88 && k < 1.14) break;
      r *= k.clamp(0.4, 2.2);
    }
    return way;
  }

  /// Three points on a circle through [from]. Another turn and hand for each [seed].
  static List<Point> ring(Point from, double radius, int seed) {
    final turn = seed * 137.5, hand = seed.isEven ? 1 : -1, middle = goFrom(from, turn, radius);
    return [for (var i = 1; i < 4; i++) goFrom(middle, turn + 180 + hand * 90.0 * i, radius)];
  }
}

/// What one passes on a way within 70 m, the best known, in the order of the way.
Future<List<(YfPlace, double)>> passed(YfIndex index, Way way, {int most = 6}) async {
  final seen = <int, (YfPlace, double)>{};
  for (var m = 0.0; m < way.along.last; m += 110) {
    for (final p in await knownPlaces(index, way.at(m).$1, within: 90, most: 8)) {
      if (seen.containsKey(p.id)) continue;
      final (at, off) = way.nearest((p.lon, p.lat));
      if (off <= 70) seen[p.id] = (p, at);
    }
  }
  final names = <String>{};
  final l = [
    for (final x in seen.values.toList()..sort((a, b) => b.$1.known.compareTo(a.$1.known)))
      if (names.add(x.$1.name)) x,
  ].take(most).toList();
  return l..sort((a, b) => a.$2.compareTo(b.$2));
}
