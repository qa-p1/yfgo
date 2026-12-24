import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/log.dart';
import '../core/settings.dart';

/// What a strap, a pedal or a crank tells, as the Bluetooth profiles have it.
enum SensorKind { heart, power, cadence }

/// Beats in a minute, from "Heart Rate Measurement" (0x2A37).
int? readHeart(List<int> b) {
  if (b.length < 2) return null;
  if (b[0] & 1 == 0) return b[1];
  return b.length < 3 ? null : b[1] | b[2] << 8;
}

/// Turns of a crank and the moment of the last one, in 1/1024 of a second.
typedef Crank = ({int turns, int time});

/// Watts and the crank, from "Cycling Power Measurement" (0x2A63).
({int? watts, Crank? crank}) readPower(List<int> b) {
  if (b.length < 4) return (watts: null, crank: null);
  final flags = b[0] | b[1] << 8, w = b[2] | b[3] << 8;
  var at = 4;
  if (flags & 1 != 0) at += 1;
  if (flags & 4 != 0) at += 2;
  if (flags & 16 != 0) at += 6;
  return (watts: w > 32767 ? 0 : w, crank: flags & 32 != 0 ? _crank(b, at) : null);
}

/// The crank from "CSC Measurement" (0x2A5B).
Crank? readCadence(List<int> b) => b.isEmpty || b[0] & 2 == 0 ? null : _crank(b, 1 + (b[0] & 1 != 0 ? 6 : 0));

Crank? _crank(List<int> b, int at) =>
    b.length < at + 4 ? null : (turns: b[at] | b[at + 1] << 8, time: b[at + 2] | b[at + 3] << 8);

/// Turns in a minute between two messages. Null when the crank did not move since.
int? turnsBetween(Crank a, Crank b) {
  final n = (b.turns - a.turns) & 0xffff, t = (b.time - a.time) & 0xffff;
  if (n == 0 || t == 0) return null;
  final r = n * 1024 * 60 / t;
  return r > 250 ? null : r.round();
}

class Sensor {
  const Sensor({required this.id, required this.name, this.joined = false, this.kinds = const {}});
  final String id, name;
  final bool joined;
  final Set<SensorKind> kinds;
}

class SensorsView {
  const SensorsView({
    this.mine = const [],
    this.found = const [],
    this.looking = false,
    this.off = false,
    this.heart,
    this.power,
    this.cadence,
  });
  final List<Sensor> mine, found;
  final bool looking;

  /// Bluetooth is off, not allowed, or this device has none.
  final bool off;
  final int? heart, power, cadence;

  SensorsView copy({List<Sensor>? mine, List<Sensor>? found, bool? looking, bool? off}) => SensorsView(
    mine: mine ?? this.mine,
    found: found ?? this.found,
    looking: looking ?? this.looking,
    off: off ?? this.off,
    heart: heart,
    power: power,
    cadence: cadence,
  );
  SensorsView tells({int? Function()? heart, int? Function()? power, int? Function()? cadence}) => SensorsView(
    mine: mine,
    found: found,
    looking: looking,
    off: off,
    heart: heart == null ? this.heart : heart(),
    power: power == null ? this.power : power(),
    cadence: cadence == null ? this.cadence : cadence(),
  );
}

/// The sensors of the person: number and name.
const _kept = Setting<Map<String, Object?>>('bike.sensors', {});

final sensorsProvider = NotifierProvider<Sensors, SensorsView>(Sensors.new);

/// Straps and pedals by Bluetooth, with the three open profiles that all makers have.
class Sensors extends Notifier<SensorsView> {
  static final _heart = Guid('180d'), _power = Guid('1818'), _speed = Guid('1816');
  final Map<String, List<StreamSubscription<Object?>>> _heard = {};
  StreamSubscription<Object?>? _scan;
  Timer? _still;
  Crank? _crank;

  @override
  SensorsView build() {
    ref.onDispose(() {
      _scan?.cancel();
      _still?.cancel();
      for (final l in _heard.values) {
        for (final s in l) {
          s.cancel();
        }
      }
    });
    final kept = ref.read(settingsProvider.notifier).get(_kept);
    return SensorsView(
      mine: [for (final e in kept.entries) Sensor(id: e.key, name: '${e.value}')],
    );
  }

  Future<bool> _ready() async {
    try {
      final ok =
          await FlutterBluePlus.isSupported &&
          await FlutterBluePlus.adapterState
                  .where((s) => s != BluetoothAdapterState.unknown)
                  .first
                  .timeout(const Duration(seconds: 4)) ==
              BluetoothAdapterState.on;
      state = state.copy(off: !ok);
      return ok;
    } on Object catch (e) {
      Log.warn('sensors', e);
      state = state.copy(off: true);
      return false;
    }
  }

  /// Looks for sensors for 15 seconds.
  Future<void> look() async {
    if (state.looking || !await _ready()) return;
    state = state.copy(looking: true, found: const []);
    _scan?.cancel();
    _scan = FlutterBluePlus.onScanResults.listen((l) {
      state = state.copy(
        found: [
          for (final r in l)
            if (!state.mine.any((m) => m.id == r.device.remoteId.str))
              Sensor(
                id: r.device.remoteId.str,
                name: r.advertisementData.advName.isEmpty ? r.device.platformName : r.advertisementData.advName,
                kinds: {
                  if (r.advertisementData.serviceUuids.contains(_heart)) SensorKind.heart,
                  if (r.advertisementData.serviceUuids.contains(_power)) SensorKind.power,
                  if (r.advertisementData.serviceUuids.contains(_speed)) SensorKind.cadence,
                },
              ),
        ],
      );
    }, onError: (Object e) => Log.warn('sensors', e));
    try {
      await FlutterBluePlus.startScan(withServices: [_heart, _power, _speed], timeout: const Duration(seconds: 15));
      await FlutterBluePlus.isScanning.where((x) => !x).first;
    } on Object catch (e) {
      Log.warn('sensors', e);
      state = state.copy(off: true);
    }
    if (ref.mounted) state = state.copy(looking: false);
  }

  Future<void> add(Sensor s) async {
    final all = ref.read(settingsProvider.notifier);
    all.put(_kept, {...all.get(_kept), s.id: s.name});
    state = state.copy(
      mine: [
        ...state.mine,
        Sensor(id: s.id, name: s.name, kinds: s.kinds),
      ],
      found: [
        for (final f in state.found)
          if (f.id != s.id) f,
      ],
    );
    await FlutterBluePlus.stopScan().catchError((Object _) {});
    await _join(s.id);
  }

  Future<void> remove(Sensor s) async {
    final all = ref.read(settingsProvider.notifier);
    all.put(_kept, {...all.get(_kept)}..remove(s.id));
    state = state.copy(
      mine: [
        for (final m in state.mine)
          if (m.id != s.id) m,
      ],
    );
    await _leave(s.id);
  }

  /// Joins all of the person's sensors, when a recording starts or the page opens. They come back by themselves when they were
  /// away.
  Future<void> join() async {
    if (state.mine.isEmpty || !await _ready()) return;
    for (final s in state.mine) {
      if (!_heard.containsKey(s.id)) unawaited(_join(s.id));
    }
  }

  Future<void> leave() async {
    for (final id in _heard.keys.toList()) {
      await _leave(id);
    }
    if (ref.mounted) state = state.tells(heart: () => null, power: () => null, cadence: () => null);
  }

  Future<void> _leave(String id) async {
    for (final s in _heard.remove(id) ?? const <StreamSubscription<Object?>>[]) {
      await s.cancel();
    }
    try {
      await BluetoothDevice.fromId(id).disconnect();
    } on Object catch (e) {
      Log.say('sensors', '${e.runtimeType}');
    }
    _joined(id, false, null);
  }

  void _joined(String id, bool on, Set<SensorKind>? kinds) {
    if (!ref.mounted) return;
    state = state.copy(
      mine: [
        for (final m in state.mine) m.id == id ? Sensor(id: id, name: m.name, joined: on, kinds: kinds ?? m.kinds) : m,
      ],
    );
  }

  Future<void> _join(String id) async {
    final d = BluetoothDevice.fromId(id), heard = _heard[id] = [];
    heard.add(
      d.connectionState.listen((s) async {
        if (s == BluetoothConnectionState.connected) {
          await _listen(d, heard);
        } else {
          final kinds = state.mine.where((m) => m.id == id).firstOrNull?.kinds ?? const {};
          _joined(id, false, null);
          // What nobody measures now is not known. An old number would be a lie.
          state = state.tells(
            heart: kinds.contains(SensorKind.heart) ? () => null : null,
            power: kinds.contains(SensorKind.power) ? () => null : null,
            cadence: kinds.contains(SensorKind.cadence) ? () => null : null,
          );
        }
      }),
    );
    try {
      // Comes back by itself each time the sensor is near again.
      await d.connect(license: License.nonprofit, mtu: null, autoConnect: true);
    } on Object catch (e) {
      Log.warn('sensors', e);
    }
  }

  Future<void> _listen(BluetoothDevice d, List<StreamSubscription<Object?>> heard) async {
    final kinds = <SensorKind>{};
    try {
      for (final s in await d.discoverServices()) {
        for (final c in s.characteristics) {
          final read = switch (c.characteristicUuid.str) {
            '2a37' => _onHeart,
            '2a63' => _onPower,
            '2a5b' => _onSpeed,
            _ => null,
          };
          if (read == null) continue;
          kinds.add(switch (c.characteristicUuid.str) {
            '2a37' => SensorKind.heart,
            '2a63' => SensorKind.power,
            _ => SensorKind.cadence,
          });
          final sub = c.onValueReceived.listen(read);
          d.cancelWhenDisconnected(sub);
          await c.setNotifyValue(true);
        }
      }
      _joined(d.remoteId.str, true, kinds);
    } on Object catch (e) {
      Log.warn('sensors', e);
    }
  }

  void _onHeart(List<int> b) {
    final h = readHeart(b);
    state = state.tells(heart: () => h == 0 ? null : h);
  }

  void _onPower(List<int> b) {
    final p = readPower(b);
    state = state.tells(power: () => p.watts);
    if (p.crank case final c?) _turn(c);
  }

  void _onSpeed(List<int> b) {
    if (readCadence(b) case final c?) _turn(c);
  }

  void _turn(Crank c) {
    final old = _crank;
    _crank = c;
    final n = old == null ? null : turnsBetween(old, c);
    if (n == null) return;
    state = state.tells(cadence: () => n);
    // Feet that rest send the same number again.
    _still?.cancel();
    _still = Timer(const Duration(seconds: 3), () => state = state.tells(cadence: () => 0));
  }
}
