import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../log.dart';
import '../settings.dart';

/// What kind of connection there is.
enum Line {
  none,

  /// Mobile data: large things wait, unless the person allowed them.
  counted,

  /// Wi-Fi or a cable.
  free,
}

/// Large downloads may also use mobile data.
const useMobileData = Setting('net.mobile', false);

final lineProvider = NotifierProvider<LineNow, Line>(LineNow.new);

class LineNow extends Notifier<Line> {
  StreamSubscription<List<ConnectivityResult>>? _hears;

  @override
  Line build() {
    ref.onDispose(() => _hears?.cancel());
    unawaited(_open());
    return Line.free; // until the system answers; most computers are never asked
  }

  /// The service that the package asks on Linux. Without its socket it throws where nobody can catch it.
  static bool get _none =>
      Platform.isLinux &&
      Platform.environment['DBUS_SYSTEM_BUS_ADDRESS'] == null &&
      !File('/var/run/dbus/system_bus_socket').existsSync() &&
      !File('/run/dbus/system_bus_socket').existsSync();

  Future<void> _open() async {
    if (_none) return;
    try {
      final c = Connectivity();
      _hears = c.onConnectivityChanged.listen(_heard, onError: (Object e) => Log.warn('line', e));
      _heard(await c.checkConnectivity());
    } on Object catch (e) {
      Log.warn('line', e); // a computer without a service for it
    }
  }

  void _heard(List<ConnectivityResult> l) {
    if (!ref.mounted) return;
    state = lineOf(l);
  }
}

Line lineOf(List<ConnectivityResult> l) {
  const free = {ConnectivityResult.wifi, ConnectivityResult.ethernet, ConnectivityResult.other, ConnectivityResult.vpn};
  if (l.contains(ConnectivityResult.mobile) && !l.contains(ConnectivityResult.wifi)) return Line.counted;
  if (l.any(free.contains)) return Line.free;
  if (l.isEmpty || l.contains(ConnectivityResult.none)) return Line.none;
  return Line.counted; // a phone over Bluetooth, a satellite
}

/// Whether something large may be loaded now.
final mayLoadProvider = Provider<bool>((ref) {
  if (ref.watch(setting(onlyOffline))) return false;
  return switch (ref.watch(lineProvider)) {
    Line.none => false,
    Line.free => true,
    Line.counted => ref.watch(setting(useMobileData)),
  };
});
