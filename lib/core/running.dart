import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'log.dart';
import 'words/words.dart';

/// Keeps yfgo alive with the screen off while something runs: guidance, a recording, stories, the wake before a stop. Android
/// shows one line of it on the lock screen. On an iPhone the location in the background does that.
abstract final class Running {
  static final Map<Object, (String, String)> _who = {};
  static (String, String)? _shown;

  /// The newest of those that run stands in the line.
  static Future<void> on(Object who, {required String title, required String text}) async {
    _who
      ..remove(who)
      ..[who] = (title, text);
    await _show();
  }

  /// Another text for the same.
  static Future<void> say(Object who, {required String title, required String text}) async {
    if (!_who.containsKey(who)) return;
    _who[who] = (title, text);
    await _show();
  }

  static Future<void> off(Object who) async {
    if (_who.remove(who) != null) await _show();
  }

  static Future<void> _line = Future.value();

  /// One after the other: a second text must not come while the service still starts.
  static Future<void> _show() => Platform.isAndroid ? _line = _line.then((_) => _one()) : Future.value();

  static Future<void> _one() async {
    final next = _who.values.lastOrNull;
    if (next == _shown) return;
    final before = _shown;
    _shown = next;
    try {
      if (next == null) {
        if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
        return;
      }
      if (before != null && await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(notificationTitle: next.$1, notificationText: next.$2);
        return;
      }
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'guide',
          channelName: w('Guidance'),
          channelDescription: w('The next turn, also with the screen off'),
          onlyAlertOnce: true,
          visibility: NotificationVisibility.VISIBILITY_PUBLIC,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWakeLock: true,
        ),
      );
      final r = await FlutterForegroundTask.startService(
        serviceId: 41,
        serviceTypes: const [ForegroundServiceTypes.location],
        notificationTitle: next.$1,
        notificationText: next.$2,
      );
      if (r is ServiceRequestFailure) Log.warn('running', r.error);
    } on Object catch (e) {
      Log.warn('running', e);
    }
  }
}
