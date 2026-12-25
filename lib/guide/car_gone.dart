import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/log.dart';
import '../core/settings.dart';
import '../core/parked.dart';

/// The Bluetooth of the car: `{'address': …, 'name': …}`. Empty without one.
const carBluetooth = Setting<Map<String, Object?>>('parked.bluetooth', {});

/// Android tells an app when a paired device goes away, also when the app is closed. When it was the car, the place of that
/// moment is written down, and yfgo takes it when it is opened next. See CarGone.kt.
abstract final class CarGone {
  static const _native = MethodChannel('yfgo/system');

  /// Address and name of all paired devices. Asks for the permission first.
  static Future<List<(String, String)>> paired() async {
    try {
      return [
        for (final d
            in await _native.invokeListMethod<Map<Object?, Object?>>('paired') ?? const <Map<Object?, Object?>>[])
          (d['address']! as String, d['name']! as String),
      ];
    } on Object catch (e) {
      Log.warn('parked', e);
      return const [];
    }
  }

  static Future<void> choose(WidgetRef ref, (String, String)? d) async {
    ref.read(settingsProvider.notifier).put(carBluetooth, d == null ? const {} : {'address': d.$1, 'name': d.$2});
    if (Platform.isAndroid) await _native.invokeMethod('car', d?.$1 ?? '');
  }

  /// Takes a place that was written down while yfgo was closed.
  static Future<void> take(WidgetRef ref) async {
    if (!Platform.isAndroid) return;
    final parked = ref.read(parkedProvider.notifier), before = ref.read(parkedProvider)?.when ?? 0;
    try {
      final m = await _native.invokeMapMethod<String, Object?>('left');
      if (m == null) return;
      final when = (m['when']! as num).toInt();
      if (before >= when) return;
      parked.here(((m['lon']! as num).toDouble(), (m['lat']! as num).toDouble()), byItself: true, when: when);
    } on Object catch (e) {
      Log.warn('parked', e);
    }
  }
}
