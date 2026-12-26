import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'log.dart';
import 'words/words.dart';

/// Keeps yfgo alive with the screen off while something runs: guidance, a recording, stories, the wake before a stop, a map that is
/// loading. Android shows one line of it on the lock screen. On an iPhone the location in the background does that.
///
/// Android has one such service for an app, and gives the location in the background only to one that was started for it. So a drive
/// that begins while a map is loading starts it again, and the end of the map does not end it for the drive.
abstract final class Running {
  static final Map<Object, _Line> _who = {};
  static _Line? _shown;

  @visibleForTesting
  static bool can = Platform.isAndroid;

  /// What needs the location stands before a map that is [loading], and the newest of those before the others.
  static Future<void> on(Object who, {required String title, required String text, bool loading = false}) async {
    _who
      ..remove(who)
      ..[who] = (title: title, text: text, loading: loading);
    await _show();
  }

  /// Another text for the same.
  static Future<void> say(Object who, {required String title, required String text}) async {
    final was = _who[who];
    if (was == null) return;
    _who[who] = (title: title, text: text, loading: was.loading);
    await _show();
  }

  static Future<void> off(Object who) async {
    if (_who.remove(who) != null) await _show();
  }

  static Future<void> _line = Future.value();

  /// One after the other: a second text must not come while the service still starts.
  static Future<void> _show() => can ? _line = _line.then((_) => _one()) : Future.value();

  /// Whether the service that runs may use the location.
  static bool _place = false;

  static Future<void> _one() async {
    final next = _who.values.where((l) => !l.loading).lastOrNull ?? _who.values.lastOrNull;
    if (next == _shown) return;
    final before = _shown;
    _shown = next;
    try {
      final runs = await FlutterForegroundTask.isRunningService;
      if (next == null) {
        if (runs) await FlutterForegroundTask.stopService();
        return;
      }
      if (runs && before != null && (_place || next.loading)) {
        await FlutterForegroundTask.updateService(notificationTitle: next.title, notificationText: next.text);
        return;
      }
      if (runs) await FlutterForegroundTask.stopService();
      _place = !next.loading;
      FlutterForegroundTask.init(
        androidNotificationOptions: next.loading
            ? AndroidNotificationOptions(
                channelId: 'maps',
                channelName: w('Offline maps'),
                channelDescription: w('How far a map is'),
                onlyAlertOnce: true,
              )
            : AndroidNotificationOptions(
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
          allowWifiLock: next.loading,
        ),
      );
      final r = await FlutterForegroundTask.startService(
        serviceId: next.loading ? 42 : 41,
        serviceTypes: [next.loading ? ForegroundServiceTypes.dataSync : ForegroundServiceTypes.location],
        notificationTitle: next.title,
        notificationText: next.text,
      );
      if (r is ServiceRequestFailure) {
        Log.warn('running', r.error);
        _shown = null; // the next text tries again
      }
    } on Object catch (e) {
      Log.warn('running', e);
    }
  }
}

typedef _Line = ({String title, String text, bool loading});
