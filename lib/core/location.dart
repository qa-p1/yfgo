import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'clock.dart';
import 'log.dart';
import 'point.dart';
import 'settings.dart';

/// What the location sensor said last.
class Here {
  const Here(this.at, {required this.when, this.off = 0, this.speed = -1, this.heading = -1, this.height});
  final Point at;

  /// Unix seconds with parts of a second.
  final double when;

  /// How far off it may be, in metres.
  final double off;

  /// Metres a second and degrees, less than 0 when not known.
  final double speed, heading;
  final double? height;

  /// Rough: only the area is known.
  bool get rough => off > 1500;
  bool get old => Clock.unix - when > 600;
}

/// Why there is no location, each with its own calm words on screen.
enum NoHere { none, notAsked, refused, refusedForGood, off, notHere }

/// How often the location is needed. The open map always needs it, and the sensor sleeps when the app is not seen and nobody asked
/// for more. [quiet] goes on with the screen off and takes the least: the diary and reminders by place. So does [long], for a
/// recording of days: seldom, but each time from the satellites, because out there nothing else knows the place to a few metres.
enum Need {
  rest,
  quiet,
  long,
  map,
  move,
  guide;

  /// It goes on while the app is not seen.
  bool get away => this == quiet || this == long || this == guide;
}

class Me {
  const Me({this.here, this.no = NoHere.notAsked, this.compass = -1, this.compassOff = -1});
  final Here? here;
  final NoHere no;

  /// Where the phone points, in degrees, less than 0 when not known.
  final double compass;

  /// How far the compass may be off, in degrees, less than 0 when not known. From 25 on it wants to be moved once.
  final double compassOff;
  bool get compassLost => compassOff >= 25;

  Point? get at => here?.at;
  Me copy({Here? here, NoHere? no, double? compass, double? compassOff}) => Me(
    here: here ?? this.here,
    no: no ?? this.no,
    compass: compass ?? this.compass,
    compassOff: compassOff ?? this.compassOff,
  );
}

const _last = Setting<List<Object?>>('me.last', []);

/// Asked once already, so the first start asks for nothing until the round button is tapped.
const askedForLocation = Setting('me.asked', false);

final meProvider = NotifierProvider<MeNow, Me>(MeNow.new);

class MeNow extends Notifier<Me> {
  StreamSubscription<Position>? _positions;
  StreamSubscription<CompassEvent>? _compass;
  Timer? _drive;
  final Map<Object, Need> _needs = {};
  Need _now = Need.rest;
  bool _away = false;

  /// Somebody sees the app, and it may know where it is.
  bool _seen = true, _may = false;

  /// `YFGO_AT=lat,lon` stands the app at a place, `YFGO_DRIVE=file.gpx` moves it along a file.
  static String? get _at => Platform.environment['YFGO_AT'];
  static String? get _file => Platform.environment['YFGO_DRIVE'];
  static bool get played => _at != null || _file != null || testAt != null;
  static Point? testAt;

  @override
  Me build() {
    ref.onDispose(() {
      _positions?.cancel();
      _compass?.cancel();
      _drive?.cancel();
    });
    if (testAt != null)
      return Me(
        here: Here(testAt!, when: Clock.unix.toDouble(), off: 8),
        no: NoHere.none,
      );
    if (_file != null) {
      Future.microtask(_play);
      return const Me(no: NoHere.none);
    }
    final at = _at?.split(',').map(double.tryParse).toList();
    if (at != null && at.length == 2 && !at.contains(null)) {
      return Me(
        here: Here((at[1]!, at[0]!), when: Clock.unix.toDouble(), off: 8),
        no: NoHere.none,
      );
    }
    // Where you were last: the map opens there at once, and it is said that it is old.
    final l = Settings.early(_last);
    final old = l.length == 3
        ? Here(((l[0]! as num).toDouble(), (l[1]! as num).toDouble()), when: (l[2]! as num).toDouble(), off: 50)
        : null;
    final life = AppLifecycleListener(
      // An iPhone gives places in the background only to what began to ask before it went there. So the diary takes over from the
      // map in the moment in which the app is left, and not after it.
      onInactive: () => beginsBefore && _needs.values.any((n) => n.away) ? _show(false) : null,
      onHide: () => _show(false),
      onShow: () => _show(true),
      // Allowed or switched on meanwhile, in the settings of the device.
      onResume: () {
        _show(true);
        if (state.no != NoHere.none && ref.read(settingsProvider.notifier).get(askedForLocation)) wake();
      },
    );
    ref.onDispose(life.dispose);
    if (Settings.early(askedForLocation)) Future.microtask(() => wake());
    return Me(here: old);
  }

  @visibleForTesting
  static bool beginsBefore = Platform.isIOS;

  void _show(bool on) {
    _seen = on;
    _change();
  }

  /// Somebody needs the location, until [done] with the same [who].
  void need(Object who, Need n) {
    _needs[who] = n;
    _change();
  }

  void done(Object who) {
    _needs.remove(who);
    _change();
  }

  void _change({bool again = false}) {
    final most = _needs.values.fold(_seen ? Need.map : Need.rest, (a, b) => b.index > a.index ? b : a);
    final away = _needs.values.any((n) => n.away);
    if (most == _now && away == _away && !again) return;
    _now = most;
    _away = away;
    if (!played && _may) _listen();
  }

  /// Asks for the permission when it was not asked yet, and starts. The answer is one of the calm states.
  Future<NoHere> ask() async {
    if (played) return NoHere.none;
    ref.read(settingsProvider.notifier).put(askedForLocation, true);
    return wake(ask: true);
  }

  Future<NoHere> wake({bool ask = false}) async {
    var no = NoHere.none;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        no = NoHere.off;
      } else {
        var p = await Geolocator.checkPermission();
        if (p == LocationPermission.denied && ask) p = await Geolocator.requestPermission();
        no = switch (p) {
          LocationPermission.denied => ask ? NoHere.refused : NoHere.notAsked,
          LocationPermission.deniedForever => NoHere.refusedForGood,
          LocationPermission.unableToDetermine => NoHere.notHere,
          _ => NoHere.none,
        };
      }
    } on Object catch (e) {
      Log.warn('location', e);
      no = NoHere.notHere; // this computer has none
    }
    if (!ref.mounted) return no;
    state = state.copy(no: no);
    _may = no == NoHere.none;
    if (_may) _change(again: true);
    return no;
  }

  Future<void> openSettings() async {
    state.no == NoHere.off ? await Geolocator.openLocationSettings() : await Geolocator.openAppSettings();
  }

  void _listen() {
    _positions?.cancel();
    _positions = null;
    // Which way the phone looks is only worth something while somebody looks at it, or hears the way by it.
    if (!_seen && _now != Need.guide) {
      _compass?.cancel();
      _compass = null;
    }
    if (_now == Need.rest) return;
    final (accuracy, metres, every) = switch (_now) {
      Need.quiet => (LocationAccuracy.medium, 60, 40),
      Need.long => (LocationAccuracy.high, 25, 60),
      Need.map => (LocationAccuracy.high, 4, 3),
      Need.move => (LocationAccuracy.high, 3, 2),
      _ => (LocationAccuracy.bestForNavigation, 0, 1),
    };
    final LocationSettings s;
    if (Platform.isAndroid) {
      s = AndroidSettings(
        accuracy: accuracy,
        distanceFilter: metres,
        intervalDuration: Duration(seconds: every),
      );
    } else if (Platform.isIOS || Platform.isMacOS) {
      s = AppleSettings(
        accuracy: accuracy,
        distanceFilter: metres,
        activityType: _now == Need.guide ? ActivityType.automotiveNavigation : ActivityType.other,
        // An iPhone that stopped by itself does not begin again by itself: the point would stand still. We stop when nobody looks.
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: _away && Platform.isIOS,
        showBackgroundLocationIndicator: _now == Need.guide,
      );
    } else {
      s = LocationSettings(accuracy: accuracy, distanceFilter: metres);
    }
    _positions = Geolocator.getPositionStream(locationSettings: s).listen(
      (p) => hear(
        Here(
          (p.longitude, p.latitude),
          when: p.timestamp.millisecondsSinceEpoch / 1000,
          off: p.accuracy,
          speed: p.speedAccuracy > 0 || p.speed > 0 ? p.speed : -1,
          heading: p.speed > 0.8 ? p.heading : -1,
          height: p.altitudeAccuracy > 0 ? p.altitude : null,
        ),
      ),
      onError: (Object e) {
        Log.warn('location', e);
        state = state.copy(no: e is LocationServiceDisabledException ? NoHere.off : NoHere.notHere);
      },
    );
    if ((Platform.isAndroid || Platform.isIOS) && (_seen || _now == Need.guide))
      _compass ??= FlutterCompass.events?.listen(_turn, onError: (_) {});
  }

  /// A new place, from the sensor or from a played file.
  void hear(Here h) {
    final last = state.here;
    // A jump of a rough answer in between is not where you are.
    if (last != null && !last.old && h.off > 200 && h.off > last.off * 4 && h.when - last.when < 20) return;
    // Standing still the answer wanders a few metres. The arrow stays.
    if (last != null && !last.old && h.speed >= 0 && h.speed < 0.4 && _now != Need.guide) {
      final d = metresBetween(last.at, h.at);
      if (d < math.max(6, h.off * 0.6) && h.off >= last.off * 0.7) return;
    }
    state = state.copy(here: h, no: NoHere.none);
    ref.read(settingsProvider.notifier).put(_last, [h.at.$1, h.at.$2, h.when]);
  }

  void _turn(CompassEvent e) {
    final v = e.heading;
    if (v == null) return;
    final off = e.accuracy ?? -1;
    if ((off - state.compassOff).abs() >= 5) state = state.copy(compassOff: off);
    final old = state.compass;
    if (old < 0) {
      state = state.copy(compass: (v + 360) % 360);
      return;
    }
    // A small filter over the circle ends the shaking: small moves are followed slowly, large ones at once.
    final d = (v - old + 540) % 360 - 180;
    if (d.abs() < 1.5) return;
    final k = d.abs() > 25 ? 0.7 : 0.25;
    state = state.copy(compass: (old + d * k + 360) % 360);
  }

  Future<void> _play() async {
    final text = await File(_file!).readAsString();
    final points = [
      for (final m in RegExp(r'<(?:trkpt|rtept|wpt)[^>]*?lat="([-\d.]+)"[^>]*?lon="([-\d.]+)"').allMatches(text))
        (double.parse(m[2]!), double.parse(m[1]!)),
    ];
    if (points.length < 2) return;
    var i = 0, part = 0.0;
    const speed = 11.0;
    _drive = Timer.periodic(const Duration(seconds: 1), (t) {
      part += speed;
      while (i < points.length - 2 && part > metresBetween(points[i], points[i + 1])) {
        part -= metresBetween(points[i], points[i + 1]);
        i++;
      }
      final b = bearingTo(points[i], points[i + 1]);
      hear(
        Here(
          goFrom(points[i], b, part),
          when: Clock.now().millisecondsSinceEpoch / 1000,
          off: 5,
          speed: speed,
          heading: b,
        ),
      );
      if (i >= points.length - 2) t.cancel();
    });
  }
}
