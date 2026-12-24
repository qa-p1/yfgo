import 'dart:async';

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

  Future<void> _open() async {
    // A computer without a service for it (Linux without NetworkManager) throws where nobody can catch it but a zone.
    await runZonedGuarded(() async {
      final c = Connectivity();
      _heard(await c.checkConnectivity());
      if (!ref.mounted) return;
      _hears = c.onConnectivityChanged.listen(_heard, onError: (Object e) => Log.warn('line', e));
    }, (e, _) => Log.say('line', 'no word from the system: ${e.runtimeType}'));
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
