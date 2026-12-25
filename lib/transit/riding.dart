import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/knock.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/running.dart';
import '../core/settings.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import '../world/rides.dart';
import 'progress.dart';

/// Wakes before each stop where one gets off, and so many seconds before it.
const wakeSetting = Setting('ride.wake', true);
const wakeBefore = Setting('ride.wake.before', 120);

class RidingView {
  const RidingView({
    required this.ride,
    required this.to,
    this.part = 0,
    this.stopsLeft = 0,
    this.seconds = 0,
    this.behind = 0,
    this.next = '',
    this.aboard = false,
    this.ringing = '',
    this.gate = false,
    this.metres,
  });

  /// Null for a wake at a place without any timetable: only the distance counts then.
  final Ride? ride;
  final Spot to;
  final int part, stopsLeft;

  /// Until one gets off, and how late the vehicle is.
  final double seconds, behind;

  /// The stop that comes next.
  final String next;
  final bool aboard;

  /// The stop for which it rings now, empty when it is quiet.
  final String ringing;

  /// The entrance of the next vehicle is near: time for the ticket.
  final bool gate;

  /// Metres to the target, for a wake by distance.
  final double? metres;

  RidePart? get now => ride?.parts.elementAtOrNull(part);
  RidePart? get vehicle => ride?.parts.skip(part).where((p) => p.rides).firstOrNull;
  bool get arrived => ride != null && part >= ride!.parts.length;
}

final ridingProvider = NotifierProvider<Riding, RidingView?>(Riding.new);

/// A ride that runs: counts the stops, wakes before the right one with a sound, a knock and a notice, with the screen off and
/// in tunnels, and goes on after the app was closed.
class Riding extends Notifier<RidingView?> {
  static File get _file => Folder.file('ride/now.json');
  Progress? _p;
  Timer? _clock, _bell;
  int _asked = 0, _notice = 0, _rang = 0;

  /// Parts for which it rang already.
  final Set<int> _woke = {};
  Here? _here;

  T _get<T extends Object>(Setting<T> s) => ref.read(settingsProvider.notifier).get(s);
  double get _now => Clock.now().millisecondsSinceEpoch / 1000;

  @override
  RidingView? build() {
    ref.listen(meProvider.select((m) => m.here), (_, h) {
      if (h != null && h.off < 80) _here = h;
    });
    ref.onDispose(() {
      _clock?.cancel();
      _bell?.cancel();
    });
    return null;
  }

  Future<void> start(Ride ride, Spot to) async {
    await stop();
    _p = Progress(ride);
    state = RidingView(ride: ride, to: to);
    _begin();
    await _keep();
  }

  /// A wake before a place, without a timetable: 700 m before it, or two minutes at the speed of now.
  Future<void> wakeAt(Spot to) async {
    await stop();
    state = RidingView(ride: null, to: to);
    _begin();
    await _keep();
  }

  void _begin() {
    final h = ref.read(meProvider).here;
    _here = h == null || h.old || h.off > 80 ? null : h;
    ref.read(meProvider.notifier).need(this, Need.guide);
    Tell.ask();
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    tick();
  }

  /// A second. Tests call it with their own.
  void tick([double? at]) {
    final v = state;
    if (v == null) return;
    final when = at ?? _now, h = _here;
    // An old position is worth nothing: under the ground the time counts.
    final p = h != null && when - h.when < 12 ? h.at : null;
    v.ride == null ? _near(v, h, when) : _ride(v, when, p);
  }

  void _near(RidingView v, Here? h, double when) {
    if (h == null) return;
    final m = metresBetween(h.at, v.to.at), speed = h.speed > 0 ? h.speed : 0.0;
    state = RidingView(ride: null, to: v.to, metres: m, ringing: v.ringing, seconds: speed > 2 ? m / speed : 0);
    final wish = speed * _get(wakeBefore);
    if (_get(wakeSetting) && m < (wish < 700 ? 700 : wish) && _woke.add(0)) _ring(v.to.title, when);
    _tell(w('{way} to {place}', {'way': ref.read(amountsProvider).way(m), 'place': v.to.title}));
  }

  void _ride(RidingView v, double when, Point? at) {
    final p = _p!, before = p.part;
    p.tick(when, at);
    final car = p.now;
    if (car != null && car.rides && _get(wakeSetting) && !_woke.contains(p.part)) {
      if (p.wakes(when, _get(wakeBefore).toDouble(), at)) {
        _woke.add(p.part);
        _ring(car.stops.last.name, when);
      }
    }
    final next = p.vehicle, first = next?.stops.firstOrNull;
    state = RidingView(
      ride: p.ride,
      to: v.to,
      part: p.part,
      stopsLeft: car != null && car.rides ? p.stopsLeft(car, when) : 0,
      seconds: car == null
          ? 0
          : car.rides
          ? p.left(car, when)
          : (next == null ? car.arrive - when : next.leave + (p.behind > 0 ? p.behind : 0) - when).toDouble(),
      behind: p.behind,
      next: p.next(when)?.name ?? '',
      aboard: p.aboard,
      ringing: p.part == before ? state!.ringing : '',
      gate: car != null && !car.rides && first != null && at != null && metresBetween(at, first.at) < 200,
    );
    if (p.part != before) {
      _quiet();
      _keep();
    }
    if (p.done) {
      Tell.cancel(TellId.stop);
      _end();
      return;
    }
    _plan(when);
    if (Clock.unix % 30 == 0) _keep();
    _refresh();
    final m = ref.read(amountsProvider);
    _tell(
      car!.rides
          ? wn(state!.stopsLeft, 'Get off at {stop}, the next one', 'Get off at {stop}, {n} stops', {
              'stop': car.stops.last.name,
            })
          : next == null
          ? w('Walk to {place}', {'place': v.to.title})
          : w('{line} at {time} from {stop}', {
              'line': next.vehicle!.line.isEmpty ? next.sign : next.vehicle!.line,
              'time': m.hour(next.leave + (p.behind > 0 ? p.behind.round() : 0)),
              'stop': first?.name ?? '',
            }),
    );
  }

  /// A notice of the system at the same moment, for the case that the phone puts yfgo to sleep. It is moved when the times move
  /// and taken away when yfgo rang itself.
  void _plan(double when) {
    final p = _p!, car = p.vehicle;
    if (!_get(wakeSetting) || car == null || _woke.contains(p.ride.parts.indexOf(car))) return;
    final at = (p.comes(car, car.stops.last) - _get(wakeBefore)).round();
    if ((at - _notice).abs() < 20 || at < when + 5) return;
    _notice = at;
    Tell.at(
      TellId.stop,
      at,
      w('Get off at {stop}', {'stop': car.stops.last.name}),
      w('In about {n} min', {'n': (_get(wakeBefore) / 60).round()}),
      route: '/ride',
      loud: true,
    );
  }

  void _ring(String stop, double when) {
    Tell.cancel(TellId.stop);
    _notice = 0;
    _rang = 0;
    final v = state!;
    state = RidingView(
      ride: v.ride,
      to: v.to,
      part: v.part,
      stopsLeft: v.stopsLeft,
      seconds: v.seconds,
      behind: v.behind,
      next: v.next,
      aboard: v.aboard,
      metres: v.metres,
      ringing: stop,
    );
    Tell.now(
      TellId.stop,
      w('Get off at {stop}', {'stop': stop}),
      w('Tap to say that you are awake.'),
      route: '/ride',
      loud: true,
    );
    void once() {
      if (_rang++ >= 12) return _bell?.cancel(); // a minute, then it has been heard or never will
      Knock.long();
      _rang.isOdd ? Speak.ring?.call() : Speak.tell(w('Get off at {stop}', {'stop': stop}));
    }

    _bell?.cancel();
    _bell = Timer.periodic(const Duration(seconds: 5), (_) => once());
    once();
  }

  void _quiet() {
    _bell?.cancel();
    _bell = null;
  }

  /// "I am awake."
  void awake() {
    _quiet();
    Tell.cancel(TellId.stop);
    final v = state;
    if (v == null || v.ringing.isEmpty) return;
    state = RidingView(
      ride: v.ride,
      to: v.to,
      part: v.part,
      stopsLeft: v.stopsLeft,
      seconds: v.seconds,
      behind: v.behind,
      next: v.next,
      aboard: v.aboard,
      metres: v.metres,
    );
    if (v.ride == null) stop();
  }

  /// "I am on it." The times begin to count from now.
  void board() {
    _p?.board(_now);
    tick();
    _keep();
  }

  /// "I am off", when it did not notice.
  void off() {
    _p?.leave(_now);
    _quiet();
    tick();
    _keep();
  }

  // Delays, from the vehicle itself.

  Future<void> _refresh() async {
    final p = _p;
    if (p == null || p.ride.from != RideFinder.transitous || Clock.unix - _asked < 60) return;
    if (_get(onlyOffline)) return;
    _asked = Clock.unix;
    final r = p.ride;
    try {
      final l = await ref
          .read(rideFinderProvider)
          .far(
            RideAsk(
              from: r.parts.first.line.first,
              to: r.parts.last.line.last,
              when: r.rides.first.planLeave - 900,
              without: const [],
            ),
          );
      final same = l.where((x) => sameRide(x, r)).firstOrNull;
      if (same == null || p != _p) return;
      p.ride = same;
      if (!p.aboard) p.behind = 0; // the new times have the delay in them
    } on Object catch (x) {
      final e = AppFailure.of(x);
      Log.say('ride', e.code);
    }
  }

  /// The same vehicles, whatever their times are now.
  static bool sameRide(Ride a, Ride b) {
    final x = a.rides.toList(), y = b.rides.toList();
    return a.parts.length == b.parts.length &&
        x.length == y.length &&
        [
          for (var i = 0; i < x.length; i++)
            x[i].planLeave == y[i].planLeave && x[i].vehicle!.line == y[i].vehicle!.line && x[i].sign == y[i].sign,
        ].every((v) => v);
  }

  String _told = '';
  void _tell(String text) {
    if (text == _told) return;
    final first = _told.isEmpty;
    _told = text;
    final title = w('To {place}', {'place': state!.to.title});
    first ? Running.on(this, title: title, text: text) : Running.say(this, title: title, text: text);
  }

  // The end, and after the app was closed.

  void _end() {
    _clock?.cancel();
    _quiet();
    _told = '';
    ref.read(meProvider.notifier).done(this);
    Running.off(this);
    if (_file.existsSync()) _file.delete().ignore();
  }

  Future<void> stop() async {
    _end();
    _woke.clear();
    _notice = _asked = 0;
    _p = null;
    state = null;
    await Tell.cancel(TellId.stop);
  }

  Future<void> _keep() async {
    final v = state, p = _p;
    if (v == null) return;
    try {
      await Folder.write(
        _file,
        utf8.encode(
          jsonEncode({
            'to': v.to.toJson(),
            'ride': ?v.ride?.toJson(),
            'part': v.part,
            'behind': p?.behind ?? 0,
            'aboard': p?.aboard ?? false,
            'woke': _woke.toList(),
          }),
        ),
      );
    } on Object catch (e) {
      Log.warn('ride', e);
    }
  }

  /// Goes on with a ride that ran when the app was closed.
  Future<bool> goOn() async {
    if (state != null || !_file.existsSync()) return false;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map, r = j['ride'] as Map?;
      final ride = r == null ? null : Ride.fromJson(r);
      final old = Clock.now().difference(_file.lastModifiedSync()).inMinutes;
      if ((ride != null && Clock.unix > ride.arrive + 1800) || old > 600) {
        await _file.delete();
        return false;
      }
      if (ride != null) {
        _p = Progress(ride)
          ..part = j['part'] as int
          ..behind = (j['behind'] as num).toDouble()
          ..aboard = j['aboard'] == true;
      }
      _woke.addAll((j['woke'] as List).cast<int>());
      state = RidingView(ride: ride, to: Spot.fromJson((j['to'] as Map).cast()), part: j['part'] as int);
      _begin();
      return true;
    } on Object catch (e) {
      Log.warn('ride', e);
      return false;
    }
  }
}
