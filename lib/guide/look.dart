import 'dart:math' as math;
import 'dart:ui';

import '../core/point.dart';
import '../world/ways.dart';

/// Where the camera looks: the compass of its back, and what the phone feels as "up".
class Look {
  const Look({required this.heading, required this.up});

  /// Degrees from north, of the direction the camera looks in.
  final double heading;

  /// The way up in the axes of the phone: x to the right, y to its top, z out of the screen. Any length.
  final (double, double, double) up;

  /// The same for a phone that is held sideways: its screen has turned, but its sensors have not.
  Look sideways() => up.$1 >= 0
      ? Look(heading: heading, up: (-up.$2, up.$1, up.$3))
      : Look(heading: heading, up: (up.$2, -up.$1, up.$3));

  /// Metres of the camera over the street.
  static const height = 1.45;

  /// Most phones see about 64 degrees along their long side.
  static const angle = 64.0;

  /// Where a point of the street, or something [over] it, is on the screen. Null when it is behind or too much to the side.
  Offset? project(Point me, Point to, Size screen, {double over = 0}) {
    final d = metresBetween(me, to), b = (bearingTo(me, to) - heading) * math.pi / 180;
    return _on(d * math.cos(b), d * math.sin(b), over - height, screen);
  }

  /// The same for metres ahead, to the right and up.
  Offset? _on(double ahead, double right, double above, Size s) {
    final (x, y, z) = up;
    final n = math.sqrt(x * x + y * y + z * z);
    if (n < 1e-6) return null;
    final u = (x / n, y / n, z / n);
    // The camera looks along -z. What is left of that without its part up or down points ahead on the ground.
    var f = (u.$3 * u.$1, u.$3 * u.$2, -1 + u.$3 * u.$3);
    final l = math.sqrt(f.$1 * f.$1 + f.$2 * f.$2 + f.$3 * f.$3);
    if (l < 0.17) return null; // it looks at the sky or at the feet
    f = (f.$1 / l, f.$2 / l, f.$3 / l);
    final r = (f.$2 * u.$3 - f.$3 * u.$2, f.$3 * u.$1 - f.$1 * u.$3, f.$1 * u.$2 - f.$2 * u.$1);
    double along(double Function((double, double, double)) of) => of(f) * ahead + of(r) * right + of(u) * above;
    final px = along((v) => v.$1), py = along((v) => v.$2), pz = along((v) => v.$3);
    if (pz > -0.4) return null;
    final k = s.longestSide / 2 / math.tan(angle / 2 * math.pi / 180) / -pz;
    return Offset(s.width / 2 + px * k, s.height / 2 - py * k);
  }
}

/// The next metres of a way as pairs on the left and right edge of a path of [wide] metres, for arrows on the street.
List<(Point, Point, Point)> arrowsAhead(Way way, double gone, {double from = 3, double to = 60, double each = 5}) => [
  for (var m = gone + from; m < math.min(gone + to, way.along.last - 1); m += each)
    () {
      final (a, _) = way.at(m);
      final (b, _) = way.at(m + 1.4);
      final d = bearingTo(a, b);
      return (goFrom(a, d - 90, 0.75), b, goFrom(a, d + 90, 0.75));
    }(),
];
