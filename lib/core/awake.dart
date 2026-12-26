import 'package:wakelock_plus/wakelock_plus.dart';

import 'log.dart';

/// Keeps the screen on while something needs it. Several can want it at once: a ticket that is shown during a drive must not switch the
/// screen off for the drive when it is closed.
abstract final class Awake {
  static final Set<Object> _who = Set.identity();
  static bool get on => _who.isNotEmpty;

  static void keep(Object who, {bool on = true}) {
    final before = Awake.on;
    on ? _who.add(who) : _who.remove(who);
    if (Awake.on == before) return;
    WakelockPlus.toggle(enable: Awake.on).catchError((Object e) => Log.say('awake', '${e.runtimeType}')).ignore();
  }
}
