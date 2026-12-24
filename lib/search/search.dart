import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/bridge/api/route.dart';
import '../core/point.dart';
import '../core/spot.dart';

/// What is looked for on a way. [line] is what is left of it.
class AlongAsk {
  const AlongAsk({required this.line, required this.to, this.by = YfBy.car, this.kind = 'fuel', this.pick = false});
  final List<Point> line;
  final Point to;
  final YfBy by;

  /// Of `assets/kinds.json`.
  final String kind;

  /// The place comes back instead of opening: it becomes a stop.
  final bool pick;
}

/// The door into search. Other folders use only this file of `search/`.
abstract final class Search {
  /// Opens search, with words in the field when there are some.
  static Future<void> ask(BuildContext context, [String words = '']) =>
      context.push('/search${words.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(words)}'}');

  /// Shows all of a kind (`cafe`, see `assets/kinds.json`) that are near, on the map and as a list.
  static Future<void> near(BuildContext context, String kind) => context.push('/near/$kind');

  /// The same around a place.
  static Future<void> nearSpot(BuildContext context, String kind, Spot at) => context.push('/near/$kind', extra: at);

  /// Places on a way, sorted by the minutes that they really add. With `pick` the chosen one comes back.
  static Future<Spot?> along(BuildContext context, AlongAsk ask) => context.push<Spot>('/along', extra: ask);

  /// Lets the person choose a place, by name or on the map. Null when they went back.
  static Future<Spot?> pick(BuildContext context, {required String title}) =>
      context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(title)}');
}
