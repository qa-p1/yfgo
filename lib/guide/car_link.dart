import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/stop.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/ui/colours.dart';
import '../core/ui/turns.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/style.dart' show hex;
import '../search/search.dart';
import '../world/ways.dart';
import 'car_map.dart';
import 'guide_map.dart';
import 'guide_service.dart';
import 'voice.dart';

/// The screen of the car: Android Auto, and CarPlay where Apple gave its yes (see `ios/Runner/CarPlay.swift`). Guidance stays
/// here. The other side only draws what [carView] says with the parts that the car allows, and tells what was tapped.
///
/// The map on that screen is a second small app in the same process, `car_map.dart`, which gets its part of the same message.
final carProvider = NotifierProvider<CarLink, bool>(CarLink.new);

/// A distance as the car wants it: a number and one of its units.
(double, String) carWay(double metres, Amounts a) {
  if (a.miles) {
    final mi = metres / 1609.344;
    if (mi >= 0.1) return (mi < 10 ? (mi * 10).round() / 10 : mi.roundToDouble(), 'mi');
    return a.yards ? (_five(metres / 0.9144), 'yd') : (_five(metres / 0.3048), 'ft');
  }
  if (metres < 995) return (_five(metres), 'm');
  final km = metres / 1000;
  return (km < 9.95 ? (km * 10).round() / 10 : km.roundToDouble(), 'km');
}

double _five(double v) => v < 10 ? v.roundToDouble() : (v / (v < 100 ? 5 : 10)).round() * (v < 100 ? 5.0 : 10.0);

Float64List _flat(Iterable<Point> l) => Float64List.fromList([
  for (final p in l) ...[p.$1, p.$2],
]);

/// So much of the way ahead is sent with each position. What is further is sent once in a while.
const carNear = 9000.0;

/// Everything that the car shows, as plain values.
///
/// [drawn] is how far the way was gone when its near part was last cut: it reaches [carNear] metres from there.
Map<String, Object?> carView(
  GuideView? v,
  Amounts a, {
  bool quiet = false,
  String accent = '',
  Here? here,
  double drawn = 0,
}) {
  final n = v?.now;
  Map<String, Object?> way(double metres) {
    final (n, unit) = carWay(math.max(0, metres), a);
    return {'metres': metres, 'n': n, 'unit': unit};
  }

  if (v == null || v.arrived) {
    return {
      'on': false,
      'arrived': v?.arrived ?? false,
      'quiet': quiet,
      if (here != null) 'at': [here.at.$1, here.at.$2],
      'turn': here == null || here.heading < 0 ? 0.0 : here.heading,
      'zoom': 15.6,
      'tilt': 0.0,
      'accent': accent,
    };
  }
  Map<String, Object?> turn(YfStep s, String words, double metres) => {
    'act': s.act.name,
    'exit': s.exit,
    'sign': turnIcon(s.act).codePoint,
    'words': words,
    'street': streetOf(s),
    'toward': s.toward,
    ...way(metres),
  };
  final step = n?.turn.step ?? v.way.steps.first;
  final gone = n?.gone ?? 0;
  final (from, i) = v.way.at(gone);
  final (to, j) = v.way.at(math.min(drawn + carNear, v.way.along.last));
  return {
    'on': true,
    'arrived': false,
    'looking': v.looking,
    'quiet': quiet,
    'to': v.going.to.title,
    'next': turn(step, n?.turn.text ?? turnWords(step), n?.turn.metres ?? 0),
    if (n?.then case final t?) 'then': turn(t.step, t.text, t.metres - n!.turn.metres),
    'lanes': [
      for (final l in n?.lanes ?? const <YfLane>[])
        {
          'arrows': [for (final x in l.arrows) x.name],
          'good': l.good,
        },
    ],
    'arrive': v.arrive,
    'seconds': v.secondsLeft,
    'left': way(v.left),
    // The map.
    'at': n == null ? [from.$1, from.$2] : [n.lon, n.lat],
    'turn': n?.heading ?? (v.way.line.length > 1 ? bearingTo(v.way.line[0], v.way.line[1]) : 0.0),
    'zoom': GuideMap.zoomOf(v) - 0.6,
    'tilt': 50.0,
    'guessed': n?.guessed ?? false,
    'accent': accent,
    'version': v.version,
    'near': _flat([from, ...v.way.line.sublist(math.min(i, j), j), to]),
    'end': [v.going.to.at.$1, v.going.to.at.$2],
  };
}

class CarLink extends Notifier<bool> {
  static const _car = MethodChannel('yfgo/car');

  /// Named here so that it is in the app: only the system calls it.
  static const screen = carMap;

  /// For tests, which have no car.
  @visibleForTesting
  static bool any = Platform.isAndroid || Platform.isIOS && const bool.fromEnvironment('YFGO_CARPLAY');

  /// What the lists on the screen of the car hold now, by their number.
  List<Spot> _places = const [];
  Timer? _soon;
  YfStop? _way;
  int _sent = -1;
  double _from = 0;

  @override
  bool build() {
    if (!any) return false;
    _car.setMethodCallHandler(_heard);
    ref.listen(guideProvider, (_, _) => _tell());
    ref.listen(meProvider.select((m) => m.here), (_, _) => ref.read(guideProvider) == null ? _tell() : null);
    ref.listen(settingsProvider, (_, _) => _tell());
    ref.onDispose(() {
      _soon?.cancel();
      _way?.stop();
    });
    // A car that was there before the app was.
    unawaited(
      _car
          .invokeMethod<bool>('ready', {'folder': Folder.root.path, 'words': _words()})
          .then((on) => on ?? false ? _connected(true) : null, onError: (Object e) => Log.warn('car', e)),
    );
    return false;
  }

  static Map<String, String> _words() => {
    'where': w('Where to?'),
    'search': w('Search'),
    'end': w('End'),
    'quiet': w('Quiet'),
    'speak': w('Speak'),
    'nothing': w('Nothing found'),
    'there': w('You are there'),
    'allow': w('Allow'),
    'place': w('yfgo needs your place to tell you the turns. Allow it on the phone.'),
  };

  void _connected(bool on) {
    if (state == on && !on) return;
    // Said again after the person allowed the place on the phone.
    state = on;
    final me = ref.read(meProvider.notifier);
    on ? me.need(this, Need.move) : me.done(this);
    _tell();
  }

  Future<Object?> _heard(MethodCall c) async {
    final guide = ref.read(guideProvider.notifier);
    switch (c.method) {
      case 'connected':
        _connected(c.arguments == true);
      case 'places':
        return _say(await _usual());
      case 'search':
        return _say(await Search.find(ref.container, '${c.arguments}'));
      case 'go':
        final i = c.arguments as int;
        return i < 0 || i >= _places.length ? w('Nothing found') : _go(_places[i]);
      case 'navigate':
        final l = await Search.find(ref.container, '${c.arguments}', most: 1);
        return l.isEmpty ? w('Nothing found') : _go(l.first);
      case 'end':
        _way?.stop();
        await guide.stop();
      case 'quiet':
        hush(ref.read(settingsProvider.notifier), on: c.arguments == true);
    }
    return null;
  }

  /// Home, work, and what was looked for last.
  Future<List<Spot>> _usual() async => {
    for (final role in const ['home', 'work']) ?ref.read(roleProvider(role))?.spot,
    for (final r in ref.read(recentsProvider)) ?r.spot,
    for (final y in ref.read(yourPlacesProvider)) y.spot,
  }.take(6).toList();

  List<Map<String, Object?>> _say(List<Spot> l) {
    _places = l;
    final at = ref.read(meProvider).at, a = ref.read(amountsProvider);
    String titleOf(Spot s) {
      final y = ref.read(yourPlaceProvider(s));
      return switch (y?.role) {
        'home' => w('Home'),
        'work' => w('Work'),
        _ => (y?.own ?? '').isEmpty ? s.title : y!.own,
      };
    }

    return [
      for (final s in l)
        {
          'title': titleOf(s),
          'text': [
            if (at != null) a.way(metresBetween(at, s.at)),
            if (s.street.isNotEmpty) s.street else s.area,
          ].where((t) => t.isNotEmpty).join(', '),
          'at': [s.at.$1, s.at.$2],
          'kind': s.kind,
        },
    ];
  }

  /// Null when guidance runs, else why not.
  Future<String?> _go(Spot to) async {
    final me = ref.read(meProvider);
    if (me.at == null) return w('Your place is not known yet.');
    _way?.stop();
    final stop = _way = YfStop(), s = ref.read(settingsProvider.notifier), avoid = {...s.get(avoidSetting)};
    try {
      final h = me.here!;
      final l = await ref
          .read(wayFinderProvider)
          .find(
            WayAsk(
              stops: [h.at, to.at],
              by: YfBy.car,
              heading: h.heading < 0 ? null : h.heading,
              most: 1,
              avoid: avoid,
              blocked: readAreas(s.get(keptAreas)),
            ),
            stop,
          );
      await ref.read(guideProvider.notifier).start(Going(way: l.first, to: to, avoid: avoid));
      unawaited(ref.read(recents).add(spot: to));
      return null;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      return e.stopped ? null : e.say;
    }
  }

  void _tell() {
    if (!state || (_soon?.isActive ?? false)) return;
    // Several things change at once with each position: one message for all of them.
    _soon = Timer(const Duration(milliseconds: 60), () {
      final v = ref.read(guideProvider), gone = v?.now?.gone ?? 0;
      final again = v != null && (v.version != _sent || (gone - _from).abs() > carNear * 0.6);
      if (again) _from = gone;
      final view = carView(
        v,
        ref.read(amountsProvider),
        quiet: ref.read(settingsProvider.notifier).get(speakerSetting) == 'silent',
        accent: hex(coloursOf(ref.read(settingsProvider.notifier).get(colourSetting)).$2.accent),
        here: ref.read(meProvider).here,
        drawn: _from,
      );
      if (again) {
        final (p, i) = v.way.at(math.min(gone + carNear, v.way.along.last));
        view['far'] = _flat([p, ...v.way.line.skip(i)]);
      }
      _sent = v?.version ?? -1;
      _car.invokeMethod<void>('view', view).catchError((Object e) => Log.warn('car', e));
    });
  }
}
