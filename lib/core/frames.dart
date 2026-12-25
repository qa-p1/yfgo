import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Measures how long the app works on its frames, for `tool/smooth.sh`. Only with `YFGO_TIMES=1`: F8 begins anew, F9 writes what was
/// measured since then.
abstract final class Frames {
  static final bool on = Platform.environment['YFGO_TIMES'] == '1';
  static final List<int> _work = [];
  static final Map<String, int> _counts = {};
  static final List<double> _map = [];
  static int _calls = 0;

  /// The map drew a picture: how long it took, and in how many parts.
  static void drew(double ms, int calls) {
    _map.add(ms);
    _calls = calls;
  }

  /// Counts something that costs work, such as a picture of the map.
  static void count(String what) {
    if (on) _counts[what] = (_counts[what] ?? 0) + 1;
  }

  static final _clock = Stopwatch()..start();

  /// Writes down when a step of the start was done.
  static void mark(String what) {
    if (on) stdout.writeln('START $what ${_clock.elapsedMilliseconds}');
  }

  static void start() {
    if (!on) return;
    mark('main');
    SchedulerBinding.instance.addPostFrameCallback((_) => mark('frame'));
    SchedulerBinding.instance.addTimingsCallback((l) => _work.addAll(l.map((t) => t.buildDuration.inMicroseconds)));
    HardwareKeyboard.instance.addHandler((e) {
      if (e is! KeyDownEvent) return false;
      if (e.logicalKey == LogicalKeyboardKey.f8) {
        _work.clear();
        _counts.clear();
        _map.clear();
      } else if (e.logicalKey == LogicalKeyboardKey.f9) {
        stdout.writeln(say());
      } else {
        return false;
      }
      return true;
    });
  }

  static String say() {
    final l = [..._work]..sort();
    final m = [..._map]..sort();
    final map = m.isEmpty
        ? 'map 0'
        : 'map ${m.length} half ${m[m.length ~/ 2].toStringAsFixed(1)} most ${m[(m.length - 1) * 95 ~/ 100].toStringAsFixed(1)} calls $_calls';
    if (l.isEmpty) return 'FRAMES 0 $map $_counts';
    String at(double p) => (l[((l.length - 1) * p).round()] / 1000).toStringAsFixed(1);
    final all = l.fold(0, (a, b) => a + b) / 1000;
    return 'FRAMES ${l.length} half ${at(0.5)} most ${at(0.95)} worst ${at(1)} all ${all.round()} ms $map $_counts';
  }
}
