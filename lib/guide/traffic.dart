import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/keys.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../world/ways.dart';

final trafficProvider = Provider<Traffic>(Traffic.new);

/// Live traffic of TomTom with the person's own free key. Without a key yfgo knows no traffic, and says so.
class Traffic {
  Traffic(this.ref);
  final Ref ref;

  String get _key => ref.read(settingsProvider.notifier).get(tomtomKey);
  bool get known => _key.isNotEmpty && !ref.read(settingsProvider.notifier).get(onlyOffline);

  /// Seconds that jams add to a way from [from] metres on. Null when nobody could tell.
  Future<double?> delay(Way way, {double from = 0}) async {
    final key = _key;
    if (!known) return null;
    final points = _thin(way, from);
    if (points.length < 2) return null;
    try {
      final a = await ref
          .read(clientProvider)
          .send(
            'POST',
            askUri(points, key),
            why: Why.traffic,
            headers: const {'content-type': 'application/json'},
            body: utf8.encode(askBody(points)),
          );
      if (a.status == 403 || a.status == 401) throw const AppFailure('key', '');
      return a.status == 200 ? readDelay(a.json) : null;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      Log.say('traffic', e.code);
      return null;
    }
  }

  /// A point each 200 m, 300 at most: enough that TomTom finds the same streets.
  static List<Point> _thin(Way w, double from) {
    final long = w.along.last - from;
    if (long < 300) return const [];
    final step = (long / 300).clamp(200, 5000).toDouble();
    return [for (var m = from; m < w.along.last; m += step) w.at(m).$1, w.line.last];
  }

  /// https://developer.tomtom.com/routing-api/documentation/tomtom-maps/calculate-route
  static Uri askUri(List<Point> l, String key) {
    String p(Point x) => '${x.$2.toStringAsFixed(5)},${x.$1.toStringAsFixed(5)}';
    return Uri.https('api.tomtom.com', '/routing/1/calculateRoute/${p(l.first)}:${p(l.last)}/json', {
      'key': key,
      'traffic': 'true',
      'computeTravelTimeFor': 'all',
    });
  }

  static String askBody(List<Point> l) => jsonEncode({
    'supportingPoints': [
      for (final p in l)
        {'latitude': double.parse(p.$2.toStringAsFixed(5)), 'longitude': double.parse(p.$1.toStringAsFixed(5))},
    ],
  });

  static double? readDelay(Object? json) {
    final r = ((json as Map?)?['routes'] as List?)?.firstOrNull as Map?;
    final s = r?['summary'] as Map?;
    final live = s?['travelTimeInSeconds'] as num?, free = s?['noTrafficTravelTimeInSeconds'] as num?;
    return live == null ? null : (free == null ? s!['trafficDelayInSeconds'] as num? ?? 0 : live - free).toDouble();
  }

  /// The colours of the streets, as a picture for a piece of the map.
  static Uri tile(String key, int z, int x, int y) =>
      Uri.https('api.tomtom.com', '/traffic/map/4/tile/flow/relative0/$z/$x/$y.png', {'key': key});
}
