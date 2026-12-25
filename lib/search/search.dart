import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/bridge/api/route.dart';
import '../core/point.dart';
import '../core/spot.dart';
import 'finder.dart';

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

  /// The best places for some words, without a page: for the screen of a car.
  static Future<List<Spot>> find(ProviderContainer box, String words, {int most = 6}) async {
    final f = Finder(box, pick: true);
    try {
      await f.type(words, entered: true);
      final a = f.answer, seen = <String>{};
      return [
        if (a?.target case final t?) Spot(at: t, name: words),
        for (final h in [?a?.lead, ...?a?.near, ...?a?.far]) Spot.of(h.place),
        ...f.online,
      ].where((s) => seen.add('${s.id ?? s.at}')).take(most).toList();
    } finally {
      f.dispose();
    }
  }

  /// Lets the person choose a place, by name or on the map. Null when they went back.
  static Future<Spot?> pick(BuildContext context, {required String title}) =>
      context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(title)}');
}
