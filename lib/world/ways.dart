import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show IconData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart' show Ph;

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/learn.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import 'area_online.dart';
import 'regions.dart';

/// The five kinds of travel that stand side by side.
enum Travel { car, moto, metro, bike, walk }

/// `bike`, `roadBike`, `gravelBike` or `mountainBike`.
const bikeSetting = Setting('bike.kind', 'bike');

/// The four riders, each with its own idea of a good way.
List<({String id, IconData icon, String name, String about})> get riders => [
  (id: 'bike', icon: Ph.basket, name: w('City'), about: w('Calm streets and cycle ways, few hills')),
  (id: 'roadBike', icon: Ph.personSimpleBike, name: w('Road'), about: w('Smooth and quick, also beside cars')),
  (id: 'gravelBike', icon: Ph.path, name: w('Gravel'), about: w('Field tracks and small roads')),
  (id: 'mountainBike', icon: Ph.mountains, name: w('Mountain'), about: w('Paths and tracks, hills are welcome')),
];

/// Wheels, prams, suitcases: no steps on any walk.
const wheelsSetting = Setting('walk.wheels', false);

/// The steepest climb for wheels in percent.
const steepestSetting = Setting('walk.steepest', 8.0);

/// What is kept off all ways, by the names of [YfAvoid].
const avoidSetting = Setting<List<String>>('way.avoid', []);

/// Areas that are never entered, on any trip, until the person takes them away.
const keptAreas = Setting<List<Object?>>('way.areas', []);

List<List<Point>> readAreas(List<Object?> l) => [
  for (final a in l)
    if (a is List)
      [
        for (final p in a)
          if (p is List && p.length == 2) ((p[0]! as num).toDouble(), (p[1]! as num).toDouble()),
      ],
];

Travel travelOf(YfBy by) => switch (by) {
  YfBy.car => Travel.car,
  YfBy.motorbike => Travel.moto,
  YfBy.transit => Travel.metro,
  YfBy.walk || YfBy.wheels => Travel.walk,
  _ => Travel.bike,
};

/// How somebody moves for one of the five, by the settings of the person.
YfBy byOf(Ref ref, Travel t) => switch (t) {
  Travel.car => YfBy.car,
  Travel.moto => YfBy.motorbike,
  Travel.metro => YfBy.transit,
  Travel.bike => YfBy.values.asNameMap()[ref.read(settingsProvider.notifier).get(bikeSetting)] ?? YfBy.bike,
  Travel.walk => ref.read(settingsProvider.notifier).get(wheelsSetting) ? YfBy.wheels : YfBy.walk,
};

/// A way over streets. What a page shows of it is asked from the core once and kept.
class Way {
  Way(this.core, {this.from = ''});
  final YfWay core;

  /// Who found it: empty for this device, else the name of the router.
  final String from;

  late final YfWayAbout about = core.about();
  late final List<Point> line = pointsOf(core.line());
  late final List<YfStep> steps = core.steps();
  late final List<YfLeg> legs = core.legs();
  late final List<YfPiece> pieces = core.pieces();

  /// Metres from the start to each point of the line.
  late final List<double> along = () {
    final out = <double>[0];
    for (var i = 1; i < line.length; i++) {
      out.add(out.last + metresBetween(line[i - 1], line[i]));
    }
    return out;
  }();

  double get metres => about.metres;
  double get seconds => about.seconds;
  Travel get travel => travelOf(about.by);

  /// The point after so many metres, and which point of the line comes next.
  (Point, int) at(double metres) {
    if (metres <= 0) return (line.first, 1);
    var a = 0, b = along.length - 1;
    if (metres >= along.last) return (line.last, b);
    while (a < b) {
      final m = (a + b) ~/ 2;
      along[m] < metres ? a = m + 1 : b = m;
    }
    final p = line[a - 1], q = line[a], long = along[a] - along[a - 1];
    final t = long <= 0 ? 1.0 : (metres - along[a - 1]) / long;
    return ((p.$1 + (q.$1 - p.$1) * t, p.$2 + (q.$2 - p.$2) * t), a);
  }

  /// Metres along the way to the point of it that is nearest to a place, and how far off it is.
  (double, double) nearest(Point to) {
    var best = double.infinity, gone = 0.0;
    for (var i = 1; i < line.length; i++) {
      final (p, t) = _on(line[i - 1], line[i], to);
      final d = metresBetween(p, to);
      if (d < best) {
        best = d;
        gone = along[i - 1] + (along[i] - along[i - 1]) * t;
      }
    }
    return (gone, best);
  }

  static (Point, double) _on(Point a, Point b, Point p) {
    final k = _cos(p.$2);
    final dx = (b.$1 - a.$1) * k, dy = b.$2 - a.$2;
    final l = dx * dx + dy * dy;
    final t = l == 0 ? 0.0 : (((p.$1 - a.$1) * k * dx + (p.$2 - a.$2) * dy) / l).clamp(0.0, 1.0);
    return ((a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t), t);
  }

  static double _cos(double lat) {
    // Good to one part in a thousand up to 80 degrees, and quick.
    final x = lat * 3.141592653589793 / 180, y = x * x;
    return 1 - y / 2 + y * y / 24 - y * y * y / 720;
  }
}

/// A question for ways.
class WayAsk {
  const WayAsk({
    required this.stops,
    required this.by,
    this.silent = const [],
    this.wish = YfWish.fast,
    this.blocked = const [],
    this.when = 0,
    this.heading,
    this.most = 3,
    this.avoid = const {},
  });
  final List<Point> stops;

  /// For each stop whether it only bends the line. May be empty.
  final List<bool> silent;
  final YfBy by;
  final YfWish wish;

  /// Areas that are not entered.
  final List<List<Point>> blocked;

  /// Unix seconds, 0 for now.
  final int when;
  final double? heading;
  final int most;

  /// Names of [YfAvoid]: `tolls`, `motorways`, `ferries`, `tunnels`, `unpaved`, `uTurns`, `steep`.
  final Set<String> avoid;
}

/// Finds ways: on the device where streets are saved, and with an open router where they are not.
final wayFinderProvider = Provider<WayFinder>(WayFinder.new);

class WayFinder {
  WayFinder(this.ref);
  final Ref ref;

  static YfAvoid avoided(Set<String> a) => YfAvoid(
    tolls: a.contains('tolls'),
    motorways: a.contains('motorways'),
    ferries: a.contains('ferries'),
    tunnels: a.contains('tunnels'),
    unpaved: a.contains('unpaved'),
    uTurns: a.contains('uTurns'),
    steep: a.contains('steep'),
  );

  /// Kinds that keep a street full of people in the evening.
  static const _people = [
    'restaurant', 'cafe', 'tea', 'fast_food', 'ice_cream', 'bakery', 'sweets', 'convenience', 'supermarket', //
    'pharmacy', 'market', 'mall', 'hotel', 'fuel', 'police', 'hospital', 'metro', 'cinema', 'theatre',
  ];

  /// The question as the core wants it, with everything that is known about the person.
  Future<YfTrip> trip(WayAsk a) async {
    final when = a.when == 0 ? Clock.unix : a.when;
    final motor = a.by == YfBy.car || a.by == YfBy.motorbike;
    var open = const <double>[];
    if (a.wish == YfWish.lit) {
      final index = (await ref.read(engineProvider.future)).index;
      final m = _middle(a.stops);
      final near = await index?.near(
        lon: m.$1.$1,
        lat: m.$1.$2,
        only: const YfFilter(flags: [], open: true, kinds: _people),
        within: m.$2 + 600,
        most: 3000,
        when: when,
      );
      open = [
        for (final n in near ?? const <YfNear>[]) ...[n.place.lon, n.place.lat],
      ];
    }
    final learn = ref.read(learnProvider);
    return YfTrip(
      stops: a.stops,
      silent: a.silent,
      by: a.by,
      wish: a.wish,
      avoid: avoided(a.avoid),
      vehicle: motor ? ref.read(vehicleProvider(a.by)).core : null,
      blocked: a.blocked,
      when: when,
      heading: a.heading,
      most: a.most,
      visited: [
        if (a.wish == YfWish.newStreets)
          for (final l in await learn.trodden()) Float64List.fromList(l),
      ],
      learnt: motor ? await learn.streets(a.by, when) : const [],
      steepest: a.by == YfBy.wheels ? ref.read(settingsProvider.notifier).get(steepestSetting) : 0,
      open: Float64List.fromList(open),
    );
  }

  static (Point, double) _middle(List<Point> l) {
    final m = (
      l.fold(0.0, (s, p) => s + p.$1) / l.length,
      l.fold(0.0, (s, p) => s + p.$2) / l.length, //
    );
    return (m, l.fold(0.0, (d, p) => metresBetween(m, p) > d ? metresBetween(m, p) : d));
  }

  /// Up to three ways, the best first. Throws an [AppFailure]: `no-streets` when nothing is saved here and the internet may not
  /// be asked, `nothing` when there is no way, `stopped`.
  Future<List<Way>> find(WayAsk a, YfStop stop) async {
    var engine = await ref.read(engineProvider.future);
    // Where no streets are saved, those around the way come from our world files. When that takes too long, the open router
    // answers, and the streets are there the next time.
    if (a.by != YfBy.transit && !a.stops.every((p) => engine.covers(p, Part.routes))) {
      final came = await ref
          .read(areaOnlineProvider)
          .roads(a.stops)
          .timeout(const Duration(seconds: 5), onTimeout: () => false);
      if (stop.stopped()) throw AppFailure('stopped', w('Stopped.'));
      if (came) engine = await ref.read(engineProvider.future);
    }
    AppFailure? why;
    if (engine.roads != null && engine.regions.isNotEmpty) {
      try {
        final l = await engine.roads!.ways(trip: await trip(a), stop: stop);
        return [for (final x in l) Way(x)];
      } on YfError catch (e) {
        why = AppFailure.of(e);
        if (why.stopped) throw why;
      }
      // Both ends lie in saved streets, so another router would not know more.
      if (why.code == 'nothing' && a.avoid.isNotEmpty && a.stops.every(_saved(engine))) {
        throw AppFailure('avoided', w('There is no way without what you avoid.'));
      }
    }
    return far(a, why);
  }

  static bool Function(Point) _saved(Engine e) =>
      (p) => e.regions.any((r) {
        if (!r.parts.containsKey(Part.routes)) return false;
        final s = jsonDecode(r.shape) as Map;
        final l = [...?(s['points'] as List?)].cast<List>();
        if (l.length < 3) return false;
        var inside = false;
        for (var i = 0, j = l.length - 1; i < l.length; j = i++) {
          final a = l[i].cast<num>(), b = l[j].cast<num>();
          if ((a[1] > p.$2) != (b[1] > p.$2) && p.$1 < (b[0] - a[0]) * (p.$2 - a[1]) / (b[1] - a[1]) + a[0])
            inside = !inside;
        }
        return inside;
      });

  static const router = 'Valhalla, FOSSGIS';

  /// Asks the open router.
  Future<List<Way>> far(WayAsk a, [AppFailure? why]) async {
    if (a.by == YfBy.transit) throw AppFailure('nothing', w('No way was found.'));
    final offline = ref.read(settingsProvider.notifier).get(onlyOffline);
    if (offline) {
      throw AppFailure(
        'no-streets',
        why == null || why.code == 'nothing' ? w('No streets are saved here, and "Only offline" is on.') : why.say,
      );
    }
    final Answer r;
    try {
      r = await ref
          .read(clientProvider)
          .get(
            routerUri(a, ref.read(vehicleProvider(a.by))),
            why: Why.way,
            keep: const Duration(minutes: 20),
            limit: const Duration(seconds: 15),
          );
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.code == 'net') {
        throw AppFailure('no-streets', w('No streets are saved here, and there is no connection.'));
      }
      rethrow;
    }
    if (r.status == 400) throw AppFailure('nothing', w('No way was found.'));
    if (r.status != 200) throw AppFailure('net', w('The router does not answer now. Try again in a moment.'));
    try {
      final l = await YfWay.fromRouter(text: r.text, by: a.by, wish: a.wish, silent: a.silent);
      return [for (final x in l) Way(x, from: router)];
    } on YfError catch (e) {
      throw AppFailure.of(e);
    }
  }

  /// The question for Valhalla: https://valhalla.github.io/valhalla/api/turn-by-turn/api-reference/
  static Uri routerUri(WayAsk a, MyVehicle v) {
    double r(double x) => (x * 1e5).roundToDouble() / 1e5;
    final heavy = v.kind == YfVehicleKind.truck && a.by == YfBy.car;
    final costing = switch (a.by) {
      YfBy.car => heavy ? 'truck' : (v.kind == YfVehicleKind.bus ? 'bus' : 'auto'),
      YfBy.motorbike => 'motorcycle',
      YfBy.walk || YfBy.wheels => 'pedestrian',
      _ => 'bicycle',
    };
    final short = a.wish == YfWish.short, quiet = a.wish == YfWish.quiet || a.wish == YfWish.cleanAir;
    final options = <String, Object>{
      if (short) 'shortest': true,
      if (a.avoid.contains('ferries')) 'use_ferry': 0,
      if (costing == 'auto' || costing == 'truck' || costing == 'motorcycle' || costing == 'bus') ...{
        if (a.avoid.contains('tolls')) 'use_tolls': 0,
        if (a.avoid.contains('motorways')) 'use_highways': 0 else if (quiet) 'use_highways': 0.2,
        if (a.avoid.contains('tunnels')) 'use_tunnels': 0,
        if (a.avoid.contains('unpaved')) 'exclude_unpaved': true,
        if (v.height > 0) 'height': v.height,
        if (v.width > 0) 'width': v.width,
        if (heavy && v.length > 0) 'length': v.length,
        if (heavy && v.weight > 0) 'weight': v.weight,
        if (v.top > 0) 'top_speed': v.top.round(),
      },
      if (costing == 'bicycle') ...{
        'bicycle_type': switch (a.by) {
          YfBy.roadBike => 'Road',
          YfBy.gravelBike => 'Cross',
          YfBy.mountainBike => 'Mountain',
          _ => 'City',
        },
        if (quiet) 'use_roads': 0.1,
        if (a.avoid.contains('steep')) 'use_hills': 0,
        if (a.avoid.contains('unpaved')) 'avoid_bad_surfaces': 1,
      },
      if (costing == 'pedestrian') ...{
        if (a.by == YfBy.wheels) 'type': 'wheelchair',
        if (a.wish == YfWish.noSteps) 'step_penalty': 43200,
        if (a.wish == YfWish.lit) 'use_lit': 1,
        if (a.avoid.contains('steep')) 'use_hills': 0,
      },
    };
    final when = DateTime.fromMillisecondsSinceEpoch(a.when * 1000);
    String two(int n) => '$n'.padLeft(2, '0');
    final json = {
      'locations': [
        for (final (i, p) in a.stops.indexed)
          {
            'lon': r(p.$1),
            'lat': r(p.$2),
            'type': i < a.silent.length && a.silent[i] ? 'through' : 'break',
            if (i == 0 && a.heading != null) 'heading': a.heading!.round(),
          },
      ],
      'costing': costing,
      if (options.isNotEmpty) 'costing_options': {costing: options},
      if (a.stops.length == 2 && a.most > 1) 'alternates': a.most - 1,
      if (a.blocked.isNotEmpty)
        'exclude_polygons': [
          for (final b in a.blocked)
            [
              for (final p in b) [r(p.$1), r(p.$2)],
            ],
        ],
      if (a.when > 0)
        'date_time': {
          'type': 1,
          'value': '${when.year}-${two(when.month)}-${two(when.day)}T${two(when.hour)}:${two(when.minute)}',
        },
      'language': Words.language,
      'units': 'kilometers',
      'turn_lanes': true,
    };
    return Uri.https('valhalla1.openstreetmap.de', '/route', {'json': jsonEncode(json)});
  }
}

/// Somebody sets off: what directions hand to guidance.
class Going {
  const Going({
    required this.way,
    required this.to,
    this.stops = const [],
    this.avoid = const {},
    this.home = false,
    this.then,
  });
  final Way way;
  final Spot to;

  /// The stops on the way that are told, in their order.
  final List<Spot> stops;
  final Set<String> avoid;

  /// It ends where it began: a round.
  final bool home;

  /// Where the person walks to from [to], when that is only a place to park.
  final Spot? then;
}
