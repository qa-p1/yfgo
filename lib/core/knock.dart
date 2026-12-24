import 'dart:io';

import 'package:flutter/services.dart';

/// Knocks that are felt in a pocket, also with the screen off: once for left, twice for right, long for the end.
abstract final class Knock {
  static const _native = MethodChannel('yfgo/system');

  /// Tests look here. Milliseconds of each knock.
  static List<List<int>>? kept;

  static Future<void> left() => _do(const [160]);
  static Future<void> right() => _do(const [110, 110]);
  static Future<void> long() => _do(const [650]);

  static Future<void> _do(List<int> times) async {
    if (kept != null) return kept!.add(times);
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      await _native.invokeMethod('knock', times);
    } on Object {
      await HapticFeedback.heavyImpact();
    }
  }
}
