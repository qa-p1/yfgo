import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'location.dart';
import 'log.dart';
import 'point.dart';
import 'settings.dart';
import 'words/amounts.dart';
import 'words/words.dart';

/// How walks are told: `time`, `steps` or `songs`.
const onFootSetting = Setting('amounts.foot', 'time');

/// Metres of one step. 0.72 until walks have taught it.
const stepSetting = Setting('walk.step', 0.72);

/// How many metres of walks it is learnt from.
const stepFromSetting = Setting('walk.step.from', 0.0);

/// A song has three and a half minutes.
const songSeconds = 210.0;

/// Walks in the words that the person likes.
class OnFoot {
  const OnFoot({this.how = 'time', this.step = 0.72, this.amounts = const Amounts()});
  final String how;
  final double step;
  final Amounts amounts;

  bool get plain => how == 'time';

  int steps(double metres) {
    final n = metres / step;
    return n < 100 ? n.round() : (n < 1000 ? (n / 10).round() * 10 : (n / 100).round() * 100);
  }

  /// 24 min, 2,400 steps, 7 songs.
  String long(double metres, double seconds) => switch (how) {
    'steps' => wn(steps(metres), '{n} step', '{n} steps', {'n': amounts.number(steps(metres))}),
    'songs' =>
      seconds < songSeconds * 0.75
          ? w('less than a song')
          : wn((seconds / songSeconds).round(), '{n} song', '{n} songs'),
    _ => amounts.time(seconds),
  };

  /// 1.7 km, or 2,400 steps.
  String way(double metres) => how == 'steps' ? long(metres, 0) : amounts.way(metres);

  /// What stands small beside [long]: the plain time and the way, so that nobody has to guess.
  String beside(double metres, double seconds) =>
      plain ? amounts.way(metres) : '${amounts.time(seconds)}, ${amounts.way(metres)}';
}

final onFootProvider = Provider<OnFoot>(
  (ref) => OnFoot(
    how: ref.watch(setting(onFootSetting)),
    step: ref.watch(setting(stepSetting)),
    amounts: ref.watch(amountsProvider),
  ),
);

/// Counts steps in the shaking of the phone: each step is one clear push upwards, 0.27 to 1.2 seconds after the last.
class StepCount {
  int count = 0;
  double _mean = 9.81, _smooth = 0, _last = -10, _top = 0;
  bool _up = false;

  void add(double seconds, double x, double y, double z) {
    final a = math.sqrt(x * x + y * y + z * z);
    _mean += (a - _mean) * 0.02;
    _smooth += (a - _mean - _smooth) * 0.35;
    if (_smooth > 0.9) {
      _up = true;
      _top = math.max(_top, _smooth);
    } else if (_up && _smooth < 0.2) {
      _up = false;
      final gap = seconds - _last;
      if (gap >= 0.27 && _top < 14) count++;
      if (gap >= 0.27) _last = seconds;
      _top = 0;
    }
  }
}

final stepLearnerProvider = Provider<StepLearner>((ref) {
  final s = StepLearner(ref);
  ref.onDispose(s.stop);
  return s;
});

/// Learns the length of the person's step during guidance on foot and recorded walks: the metres of the satellites by the steps
/// of the phone. Only good stretches of 150 m count.
class StepLearner {
  StepLearner(this.ref);
  final Ref ref;
  StreamSubscription<AccelerometerEvent>? _shaking;
  ProviderSubscription<Here?>? _places;
  StepCount _steps = StepCount();
  Here? _from;
  double _metres = 0;
  int _before = 0;

  void start() {
    if (_shaking != null || !(Platform.isAndroid || Platform.isIOS)) return;
    _steps = StepCount();
    _from = null;
    _shaking = accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval).listen(
      (e) => _steps.add(e.timestamp.microsecondsSinceEpoch / 1e6, e.x, e.y, e.z),
      onError: (Object e) => Log.warn('steps', e),
      cancelOnError: true,
    );
    _places = ref.container.listen(meProvider.select((m) => m.here), (_, h) {
      if (h != null) place(h, _steps.count);
    });
  }

  void stop() {
    _shaking?.cancel();
    _shaking = null;
    _places?.close();
    _places = null;
  }

  /// A new place, and how many steps there were until then.
  void place(Here h, int steps) {
    final f = _from;
    if (h.off > 20) return;
    if (f == null || h.when - f.when > 20 || h.speed > 3) {
      _from = h;
      _metres = 0;
      _before = steps;
      return;
    }
    final d = metresBetween(f.at, h.at);
    if (d < 8) return; // shaking of the place itself would add up
    _metres += d;
    _from = h;
    if (_metres < 150) return;
    final n = steps - _before, long = n == 0 ? 0.0 : _metres / n;
    if (long > 0.4 && long < 1.15) {
      final s = ref.read(settingsProvider.notifier), from = s.get(stepFromSetting);
      // The first walks count much, later ones less, so it follows slowly.
      final k = _metres / (_metres + math.min(from, 6000));
      s
        ..put(stepSetting, s.get(stepSetting) + (long - s.get(stepSetting)) * (from == 0 ? 1 : k))
        ..put(stepFromSetting, from + _metres);
    }
    _metres = 0;
    _before = steps;
  }
}
