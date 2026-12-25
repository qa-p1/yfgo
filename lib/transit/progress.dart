import 'dart:math' as math;

import '../core/point.dart';
import '../world/rides.dart';

/// Where somebody is on a ride. Time carries it, and each good position puts it right: under the ground there is only the time
/// since the last thing that was sure.
class Progress {
  Progress(this.ride);
  Ride ride;

  /// The part that runs now. After the last one it is `ride.parts.length`.
  int part = 0;

  /// Seconds that the vehicle is behind its times. Learnt from positions, and from "I am on it".
  double behind = 0;

  /// The person said that they are in the vehicle, or a position showed it.
  bool aboard = false;
  double _fixed = 0;

  bool get done => part >= ride.parts.length;
  RidePart? get now => done ? null : ride.parts[part];

  /// The vehicle that runs now, or the next one.
  RidePart? get vehicle => done ? null : ride.parts.skip(part).where((p) => p.rides).firstOrNull;

  /// When the vehicle is at a stop, as far as anybody knows.
  double comes(RidePart p, RideStop s) {
    final t = s.come > 0 ? s.come : s.go;
    return t + (identical(p, now) ? behind : math.max(0, behind));
  }

  /// "I am on it": it left at this moment.
  void board(double when) {
    final v = vehicle;
    if (v == null) return;
    part = ride.parts.indexOf(v);
    aboard = true;
    behind = when - v.leave;
    _fixed = when;
  }

  /// "I am off."
  void leave(double when) {
    if (done) return;
    part++;
    aboard = false;
    behind = math.max(0, behind);
  }

  /// A second went by. [at] is a position that is good to 80 m, null without one.
  void tick(double when, [Point? at]) {
    // Several short parts may end at once.
    for (var i = 0; i < ride.parts.length + 1 && !done; i++) {
      final p = now!, before = part;
      p.rides ? _riding(p, when, at) : _walking(p, when, at);
      if (part == before) return;
    }
  }

  void _walking(RidePart p, double when, Point? at) {
    final next = ride.parts.skip(part + 1).where((x) => x.rides).firstOrNull;
    if (next == null) {
      // The last walk ends at the door.
      final end = p.line.isEmpty ? null : p.line.last;
      if (at != null && end != null ? metresBetween(at, end) < 35 : when > p.arrive + behind + 240) part++;
      return;
    }
    // On the platform one waits. In the vehicle is who moves away with it, or when its time has come and nobody sees more.
    if (at != null) {
      final (gone, off) = _on(next, at);
      if (off < 90 && gone > 260 && metresBetween(at, next.stops.first.at) > 260 && when > next.leave - 90) {
        part = ride.parts.indexOf(next);
        aboard = true;
        _by(next, gone, when);
      }
      return;
    }
    if (when > next.leave + math.max(0, behind)) part = ride.parts.indexOf(next);
  }

  void _riding(RidePart p, double when, Point? at) {
    if (at != null) {
      final (gone, off) = _on(p, at);
      if (off < 120) {
        if (gone > 200) aboard = true;
        _by(p, gone, when);
      } else if (p.stops.isNotEmpty && metresBetween(at, p.stops.last.at) < 250 && left(p, when) < 60) {
        return leave(when);
      }
    }
    // Out of the vehicle: a minute after it came, or when one walks away from the stop.
    final end = comes(p, p.stops.last);
    if (when > end + (at == null || _fixed < when - 60 ? 60 : 25)) leave(when);
  }

  /// How far along its line, and how far beside it.
  static (double, double) _on(RidePart p, Point at) {
    var best = double.infinity, gone = 0.0, sum = 0.0;
    final l = p.line.length > 1 ? p.line : [for (final s in p.stops) s.at];
    for (var i = 1; i < l.length; i++) {
      final a = l[i - 1], b = l[i], k = math.cos(at.$2 * math.pi / 180);
      final dx = (b.$1 - a.$1) * k, dy = b.$2 - a.$2, n = dx * dx + dy * dy;
      final t = n == 0 ? 0.0 : (((at.$1 - a.$1) * k * dx + (at.$2 - a.$2) * dy) / n).clamp(0.0, 1.0);
      final long = metresBetween(a, b), d = metresBetween(at, (a.$1 + (b.$1 - a.$1) * t, a.$2 + dy * t));
      if (d < best) {
        best = d;
        gone = sum + long * t;
      }
      sum += long;
    }
    return (gone, best);
  }

  /// Metres of each stop along the line.
  final Map<RidePart, List<double>> _where = {};
  List<double> _stopsOf(RidePart p) => _where[p] ??= () {
    var least = 0.0;
    return [for (final s in p.stops) least = math.max(least, _on(p, s.at).$1)];
  }();

  /// Puts the time right by the metres that are done.
  void _by(RidePart p, double gone, double when) {
    final l = _stopsOf(p);
    for (var i = 1; i < l.length; i++) {
      if (gone > l[i] && i < l.length - 1) continue;
      final a = p.stops[i - 1], b = p.stops[i], long = l[i] - l[i - 1];
      final from = (a.go > 0 ? a.go : a.come).toDouble(), to = (b.come > 0 ? b.come : b.go).toDouble();
      // In a station it waits, and that says nothing about being late.
      if (gone - l[i - 1] < 60 && i > 1) return;
      final t = long <= 0 ? 1.0 : ((gone - l[i - 1]) / long).clamp(0.0, 1.0);
      behind = when - (from + (to - from) * t);
      _fixed = when;
      return;
    }
  }

  /// Seconds until the vehicle is at the stop where one gets off.
  double left(RidePart p, double when) => p.stops.isEmpty ? 0 : comes(p, p.stops.last) - when;

  /// Stops until that one, this one counted.
  int stopsLeft(RidePart p, double when) => p.stops.skip(1).where((s) => comes(p, s) > when).length;

  /// The stop that comes next.
  RideStop? next(double when) => now?.stops.skip(1).where((s) => comes(now!, s) > when).firstOrNull;

  /// Whether it is time to wake somebody who gets off at the end of this part: so many seconds before, or that close to it.
  bool wakes(double when, double before, [Point? at]) {
    final p = now;
    if (p == null || !p.rides || p.stops.length < 2 || !(aboard || at == null)) return false;
    final last = p.stops[p.stops.length - 2], from = (last.go > 0 ? last.go : last.come) + behind;
    if (when >= comes(p, p.stops.last) - before) return true;
    if (at == null) return false;
    final way = _stopsOf(p), all = way.last, gone = _on(p, at).$1;
    // The speed between the last two stops says how many metres the wish is.
    final speed = (all - way[way.length - 2]) / math.max(20, comes(p, p.stops.last) - from);
    return metresBetween(at, p.stops.last.at) < math.max(350, speed * before) && all - gone < speed * before + 350;
  }
}
