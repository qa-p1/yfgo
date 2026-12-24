import 'dart:math' as math;

/// Ends the shaking of a compass: small changes while you stand are not shown, and a real turn is followed smoothly.
class Steady {
  double? _shown;

  /// Degrees that a compass moves by itself.
  static const noise = 5.0;

  double? get value => _shown;

  /// Takes what the sensor says and gives what is shown, 0 to 360.
  double take(double heading, {bool moving = false}) {
    final was = _shown;
    if (was == null) return _shown = heading % 360;
    final d = (heading - was + 540) % 360 - 180;
    if (d.abs() < (moving ? 2 : noise)) return was;
    // A large turn is followed at once, a small one in steps.
    final k = d.abs() > 60 ? 1.0 : math.max(0.35, d.abs() / 60);
    return _shown = (was + d * k) % 360;
  }
}
