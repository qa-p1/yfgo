import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/spot.dart';

/// The door into the page of a place. Other folders use only this file of `place/`.
abstract final class Place {
  static Future<void> open(BuildContext context, Spot spot) => context.push('/place', extra: spot);

  /// The sheet that shares a place: a card, a link, a code, plain words.
  static Future<void> share(BuildContext context, Spot spot) => context.push('/place/share', extra: spot);
}
