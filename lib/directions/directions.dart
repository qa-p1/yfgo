import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/bridge/api/route.dart';
import '../core/spot.dart';

/// What directions are asked for.
class DirectionsAsk {
  const DirectionsAsk({required this.to, this.from, this.by, this.wish, this.stops = const [], this.go = false});
  final Spot to;

  /// Null is where you are.
  final Spot? from;
  final YfBy? by;
  final YfWish? wish;
  final List<Spot> stops;

  /// Starts guidance at once with the best way.
  final bool go;
}

/// The door into directions. Other folders use only this file of `directions/`.
abstract final class Directions {
  static Future<void> open(
    BuildContext context,
    Spot to, {
    Spot? from,
    YfBy? by,
    YfWish? wish,
    List<Spot> stops = const [],
  }) => context.push(
    '/directions',
    extra: DirectionsAsk(to: to, from: from, by: by, wish: wish, stops: stops),
  );

  static Future<void> start(BuildContext context, Spot to, {YfBy? by, YfWish? wish}) => context.push(
    '/directions',
    extra: DirectionsAsk(to: to, by: by, wish: wish, go: true),
  );

  /// A way that is made already: a round trip, a heart, a file. Shown with Start, heights and so on.
  /// [from] is the router that found it, empty for this device.
  static Future<void> show(BuildContext context, YfWay way, {String title = '', String from = ''}) =>
      context.push('/directions/way', extra: from.isEmpty ? (way, title) : (way, title, from));
}
