import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/spot.dart';

/// The door into search. Other folders use only this file of `search/`.
abstract final class Search {
  /// Opens search, with words in the field when there are some.
  static Future<void> ask(BuildContext context, [String words = '']) =>
      context.push('/search${words.isEmpty ? '' : '?q=${Uri.encodeQueryComponent(words)}'}');

  /// Shows all of a kind (`cafe`, see `assets/kinds.json`) that are near, on the map and as a list.
  static Future<void> near(BuildContext context, String kind) => context.push('/near/$kind');

  /// Lets the person choose a place, by name or on the map. Null when they went back.
  static Future<Spot?> pick(BuildContext context, {required String title}) =>
      context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(title)}');
}
