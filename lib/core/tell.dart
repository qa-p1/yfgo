import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'clock.dart';
import 'log.dart';
import 'words/words.dart';

/// Notices of the system: when it is time to leave, before your stop, when the parking meter ends. They come also when yfgo is
/// closed, except on Linux, where nothing can be planned: there yfgo has to be open.
abstract final class Tell {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static Future<bool>? _ready;

  /// The page that a tap on a notice wants. The app listens and goes there.
  static final ValueNotifier<String?> wants = ValueNotifier(null);
  static final Map<int, Timer> _timers = {};

  /// What was told, for tests. Nothing is shown then.
  @visibleForTesting
  static List<(int id, int? when, String title, String text)>? kept;

  static Future<bool> _open() => _ready ??= () async {
    try {
      final ok = await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: const DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          macOS: const DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: LinuxInitializationSettings(defaultActionName: w('Open')),
          windows: const WindowsInitializationSettings(
            appName: 'yfgo',
            appUserModelId: 'io.github.qap1.yfgo',
            guid: '7c0d1a52-5b1c-4d5c-9a3a-2f1f4be7a9c1',
          ),
        ),
        onDidReceiveNotificationResponse: (r) => wants.value = r.payload,
      );
      final start = Platform.isLinux ? null : await _plugin.getNotificationAppLaunchDetails();
      if (start?.didNotificationLaunchApp ?? false) wants.value = start?.notificationResponse?.payload;
      return ok ?? true;
    } on Object catch (e) {
      Log.warn('tell', e);
      return false;
    }
  }();

  /// Asks once whether notices may be shown. Call it when the person wants something that needs them.
  static Future<bool> ask() async {
    if (kept != null) return true;
    if (!await _open()) return false;
    try {
      if (Platform.isAndroid) {
        return await _plugin
                .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
                ?.requestNotificationsPermission() ??
            false;
      }
      if (Platform.isIOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
                ?.requestPermissions(alert: true, sound: true) ??
            false;
      }
      if (Platform.isMacOS) {
        return await _plugin
                .resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
                ?.requestPermissions(alert: true, sound: true) ??
            false;
      }
      return true;
    } on Object catch (e) {
      Log.warn('tell', e);
      return false;
    }
  }

  static NotificationDetails _how(bool loud) => NotificationDetails(
    android: AndroidNotificationDetails(
      loud ? 'wake' : 'tell',
      loud ? w('Wake me') : w('Reminders'),
      importance: loud ? Importance.max : Importance.high,
      priority: loud ? Priority.max : Priority.high,
      category: loud ? AndroidNotificationCategory.alarm : AndroidNotificationCategory.reminder,
      fullScreenIntent: loud,
      audioAttributesUsage: loud ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification,
    ),
    iOS: DarwinNotificationDetails(
      interruptionLevel: loud ? InterruptionLevel.timeSensitive : InterruptionLevel.active,
    ),
    macOS: const DarwinNotificationDetails(),
    linux: const LinuxNotificationDetails(),
    windows: const WindowsNotificationDetails(),
  );

  /// A turn on the lock screen and on a watch: one knock for left, two for right. Each takes the place of the one before, without a sound.
  static Future<void> turn(String title, String text, {bool? left}) async {
    if (kept != null) return kept!.add((TellId.turn, null, title, text));
    if (!await _open()) return;
    try {
      final knocks = Int64List.fromList(left == null ? [0, 60] : (left ? [0, 220] : [0, 130, 130, 130]));
      await _plugin.show(
        id: TellId.turn,
        title: title,
        body: text,
        payload: '/guide',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            // The knock belongs to the channel, so each has its own.
            left == null ? 'turn' : (left ? 'turn-left' : 'turn-right'),
            left == null ? w('Turns') : (left ? w('Turns to the left') : w('Turns to the right')),
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.navigation,
            visibility: NotificationVisibility.public,
            playSound: false,
            enableVibration: true,
            vibrationPattern: knocks,
            timeoutAfter: 40000,
          ),
          iOS: const DarwinNotificationDetails(
            presentSound: false,
            presentAlert: false,
            presentBanner: false,
            presentList: true,
            interruptionLevel: InterruptionLevel.active,
          ),
        ),
      );
    } on Object catch (e) {
      Log.warn('tell', e);
    }
  }

  /// Shows a notice now. [route] is the page that a tap opens. A notice with the same [id] is replaced.
  static Future<void> now(int id, String title, String text, {String? route, bool loud = false}) async {
    if (kept != null) return kept!.add((id, null, title, text));
    if (!await _open()) return;
    try {
      await _plugin.show(id: id, title: title, body: text, notificationDetails: _how(loud), payload: route);
    } on Object catch (e) {
      Log.warn('tell', e);
    }
  }

  /// Shows a notice at a moment, in Unix seconds, also when yfgo is closed then.
  static Future<void> at(int id, int when, String title, String text, {String? route, bool loud = false}) async {
    if (kept != null) return kept!.add((id, when, title, text));
    if (when <= Clock.unix) return now(id, title, text, route: route, loud: loud);
    if (!await _open()) return;
    try {
      if (Platform.isLinux) {
        _timers[id]?.cancel();
        final wait = Duration(seconds: when - Clock.unix);
        _timers[id] = Timer(wait, () => now(id, title, text, route: route, loud: loud));
        return;
      }
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: text,
        scheduledDate: tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, when * 1000),
        notificationDetails: _how(loud),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: route,
      );
    } on Object catch (e) {
      Log.warn('tell', e);
    }
  }

  static Future<void> cancel(int id) async {
    kept?.removeWhere((k) => k.$1 == id);
    _timers.remove(id)?.cancel();
    if (kept != null || _ready == null && !(Platform.isAndroid || Platform.isIOS)) return;
    if (!await _open()) return;
    try {
      await _plugin.cancel(id: id);
    } on Object catch (e) {
      Log.warn('tell', e);
    }
  }
}

/// The numbers of the notices, so that none takes the place of another by accident. Rows of the database use [of].
abstract final class TellId {
  static const leave = 1, meter = 2, stop = 3, pause = 4, record = 5, ticket = 6, lastTrain = 7, service = 8, turn = 9;

  /// A number of its own for something with an id, above 1000.
  static int of(String id) => 1000 + (id.hashCode & 0x3fffffff);
}
