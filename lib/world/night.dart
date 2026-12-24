import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/sources.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import 'download.dart';
import 'regions.dart';
import 'update.dart';

/// The same name is in ios/Runner/Info.plist and AppDelegate.swift.
const _task = 'io.github.qap1.yfgo.maps';

/// Asks the system to wake yfgo now and then on Wi-Fi with enough battery: Android every 12 hours, an iPhone when it is on a
/// charger. There new maps are loaded, and downloads that were not finished go on.
Future<void> planNight(bool on) async {
  if (!Platform.isAndroid && !Platform.isIOS) return; // a computer does it while yfgo is open
  try {
    final m = Workmanager();
    if (!on) return await m.cancelByUniqueName(_task);
    await m.initialize(nightWork);
    final rules = Constraints(
      networkType: NetworkType.unmetered,
      requiresBatteryNotLow: true,
      requiresCharging: Platform.isIOS,
    );
    if (Platform.isAndroid) {
      await m.registerPeriodicTask(
        _task,
        _task,
        frequency: const Duration(hours: 12),
        initialDelay: const Duration(hours: 6),
        constraints: rules,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } else {
      await m.registerProcessingTask(_task, _task, initialDelay: const Duration(hours: 6), constraints: rules);
    }
  } on Object catch (e) {
    Log.warn('night', e);
  }
}

/// Runs in an engine without a screen.
@pragma('vm:entry-point')
void nightWork() => Workmanager().executeTask((_, _) async {
  WidgetsFlutterBinding.ensureInitialized();
  return work(open: true);
});

/// Loads what is new, for nine minutes at most: Android ends the work after ten. True when nothing is left.
Future<bool> work({bool open = false, ProviderContainer? container, Duration most = const Duration(minutes: 9)}) async {
  if (open) {
    await Folder.open();
    await Settings.open();
    await Future.wait([Core.open(), Sources.open(), Kinds.open(), Regions.open()]);
    final own = Settings.early(languageSetting);
    await Words.use(own == 'system' ? WidgetsBinding.instance.platformDispatcher.locale.languageCode : own);
  }
  final box = container ?? ProviderContainer(retry: (_, _) => null);
  try {
    final sub = box.listen(downloadsProvider, (_, _) {});
    await box.read(updatesProvider).look(woken: true);
    await Future<void>.delayed(const Duration(milliseconds: 500)); // downloads from before are found meanwhile
    final end = DateTime.now().add(most);
    bool works() => box
        .read(downloadsProvider)
        .any((l) => l.stage == LoadStage.runs || l.stage == LoadStage.waits || l.stage == LoadStage.line);
    while (works() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    final done = !works();
    sub.close();
    if (Platform.isIOS) await planNight(true); // each processing task runs once
    return done;
  } on Object catch (e) {
    Log.warn('night', e);
    return false;
  } finally {
    if (container == null) box.dispose();
  }
}
