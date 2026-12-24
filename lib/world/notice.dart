import 'dart:async';
import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/log.dart';
import '../core/words/words.dart';
import 'download.dart';

/// While a map is loading, Android shows a notice with how far it is, and leaves yfgo running when another app is in front. On an
/// iPhone the system gives an app half a minute after it goes away; then the download rests and goes on when yfgo is open again,
/// or at night.
final noticeProvider = Provider<Notice>((ref) {
  final n = Notice(ref);
  ref.onDispose(n.close);
  return n;
});

class Notice {
  Notice(this._ref) {
    if (Platform.isAndroid) _ref.listen(downloadsProvider, (_, l) => _heard(l));
  }
  final Ref _ref;
  static const _id = 42;
  bool _on = false, _busy = false;
  String _said = '';

  Future<void> _heard(List<Loading> l) async {
    final now = l.where((l) => l.stage == LoadStage.runs && !l.wish.auto).firstOrNull;
    final text = now == null ? '' : '${now.wish.name}, ${(now.share * 100).round()}%';
    if (text == _said || _busy) return;
    _busy = true;
    _said = text;
    try {
      if (now == null) {
        if (_on) await FlutterForegroundTask.stopService();
        _on = false;
      } else if (_on) {
        await FlutterForegroundTask.updateService(notificationTitle: w('Saving maps'), notificationText: text);
      } else if (!await FlutterForegroundTask.isRunningService) {
        // While guidance runs, its own notice keeps yfgo alive.
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'maps',
            channelName: w('Offline maps'),
            channelDescription: w('How far a map is'),
            onlyAlertOnce: true,
          ),
          iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.nothing(),
            allowWakeLock: true,
            allowWifiLock: true,
          ),
        );
        final r = await FlutterForegroundTask.startService(
          serviceId: _id,
          serviceTypes: const [ForegroundServiceTypes.dataSync],
          notificationTitle: w('Saving maps'),
          notificationText: text,
        );
        _on = r is ServiceRequestSuccess;
        if (r is ServiceRequestFailure) Log.warn('notice', r.error);
      }
    } on Object catch (e) {
      Log.warn('notice', e);
    } finally {
      _busy = false;
    }
  }

  void close() {
    if (_on) FlutterForegroundTask.stopService().ignore();
  }
}
