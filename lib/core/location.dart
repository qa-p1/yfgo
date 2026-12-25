import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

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

/// How often the location is needed. The sensor sleeps when nobody needs it. [quiet] goes on with the screen off and takes the
/// least: the diary and reminders by place.
enum Need { rest, quiet, map, move, guide }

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
    if (Settings.early(askedForLocation)) Future.microtask(() => wake());
    return Me(here: old);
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

  void _change() {
    final most = _needs.values.fold(Need.rest, (a, b) => b.index > a.index ? b : a);
    final away = _needs.containsValue(Need.quiet) || most == Need.guide;
    if (most == _now && away == _away) return;
    _now = most;
    _away = away;
    if (!played && state.no == NoHere.none) _listen();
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
    state = state.copy(no: no);
    if (no == NoHere.none) {
      if (_now.index < Need.map.index) _now = Need.map;
      _listen();
    }
    return no;
  }

  Future<void> openSettings() async {
    state.no == NoHere.off ? await Geolocator.openLocationSettings() : await Geolocator.openAppSettings();
  }

  void _listen() {
    _positions?.cancel();
    _positions = null;
    if (_now == Need.rest) {
      _compass?.cancel();
      _compass = null;
      return;
    }
    final (accuracy, metres, every) = switch (_now) {
      Need.quiet => (LocationAccuracy.medium, 60, 40),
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
        pauseLocationUpdatesAutomatically: _now == Need.map && !_away,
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
    if (Platform.isAndroid || Platform.isIOS) _compass ??= FlutterCompass.events?.listen(_turn, onError: (_) {});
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
