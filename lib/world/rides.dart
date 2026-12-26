import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/transit.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/lines.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import 'area_online.dart';
import 'regions.dart';

/// `time`, `changes`, `walking` or `price`.
const careSetting = Setting('ride.care', 'time');

/// Kinds that the person does not take, by the names of [YfClass].
const withoutSetting = Setting<List<String>>('ride.without', []);

/// Cycle to the first stop, or from the last one.
const bikeFirst = Setting('ride.bike.first', false), bikeLast = Setting('ride.bike.last', false);

/// A stop of a ride, with the planned and the expected times in Unix seconds.
class RideStop {
  const RideStop({
    required this.name,
    required this.at,
    this.id = '',
    this.platform = '',
    this.come = 0,
    this.go = 0,
    this.planCome = 0,
    this.planGo = 0,
    this.cancelled = false,
  });
  final String id, name, platform;
  final Point at;
  final int come, go, planCome, planGo;
  final bool cancelled;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'platform': platform,
    'at': [at.$1, at.$2],
    'come': come,
    'go': go,
  };
  factory RideStop.fromJson(Map j) => RideStop(
    id: j['id'] as String,
    name: j['name'] as String,
    platform: j['platform'] as String,
    at: ((j['at'] as List)[0] as double, (j['at'] as List)[1] as double),
    come: j['come'] as int,
    go: j['go'] as int,
    planCome: j['come'] as int,
    planGo: j['go'] as int,
  );
}

/// One part of a ride: a walk, a bicycle, or a vehicle.
class RidePart {
  const RidePart({
    required this.by,
    required this.leave,
    required this.arrive,
    this.planLeave = 0,
    this.planArrive = 0,
    this.live = false,
    this.metres = 0,
    this.line = const [],
    this.vehicle,
    this.sign = '',
    this.stops = const [],
    this.about = 0,
    this.last = false,
    this.door = '',
    this.cancelled = false,
    this.news = const [],
  });

  /// `transit` for a vehicle.
  final YfBy by;
  final int leave, arrive, planLeave, planArrive;

  /// The times are of now, from the vehicle itself, and not only the timetable.
  final bool live;
  final double metres;
  final List<Point> line;
  final YfRideVehicle? vehicle;

  /// What stands on its front.
  final String sign;
  final List<RideStop> stops;

  /// It has no real minutes and comes about every so many. 0 for a real timetable.
  final int about;

  /// No later one goes there today.
  final bool last;

  /// The entrance or the exit of the station that is nearest. Empty when not known.
  final String door;
  final bool cancelled;

  /// What the operator says about it: works, a lift that does not run.
  final List<String> news;

  Map<String, Object?> toJson() => {
    'by': by.name,
    'leave': leave,
    'arrive': arrive,
    'planLeave': planLeave,
    'planArrive': planArrive,
    'live': live,
    'metres': metres,
    'line': packLine(line),
    if (vehicle case final v?)
      'vehicle': {'line': v.line, 'long': v.long, 'colour': v.colour, 'class': v.class_.name, 'agency': v.agency},
    'sign': sign,
    'stops': [for (final s in stops) s.toJson()],
    'about': about,
    'last': last,
    'door': door,
  };
  factory RidePart.fromJson(Map j) {
    final v = j['vehicle'] as Map?;
    return RidePart(
      by: YfBy.values.byName(j['by'] as String),
      leave: j['leave'] as int,
      arrive: j['arrive'] as int,
      planLeave: j['planLeave'] as int,
      planArrive: j['planArrive'] as int,
      live: j['live'] == true,
      metres: (j['metres'] as num).toDouble(),
      line: unpackLine(j['line'] as String),
      vehicle: v == null
          ? null
          : YfRideVehicle(
              line: v['line'] as String,
              long: v['long'] as String,
              colour: v['colour'] as int?,
              class_: YfClass.values.byName(v['class'] as String),
              agency: v['agency'] as String,
            ),
      sign: j['sign'] as String,
      stops: [for (final s in j['stops'] as List) RideStop.fromJson(s as Map)],
      about: j['about'] as int,
      last: j['last'] == true,
      door: j['door'] as String,
    );
  }

  RidePart withDoor(String d) => RidePart(
    by: by,
    leave: leave,
    arrive: arrive,
    planLeave: planLeave,
    planArrive: planArrive,
    live: live,
    metres: metres,
    line: line,
    vehicle: vehicle,
    sign: sign,
    stops: stops,
    about: about,
    last: last,
    door: d,
    cancelled: cancelled,
    news: news,
  );

  bool get rides => vehicle != null;
  int get late => live && planLeave > 0 ? leave - planLeave : 0;
}

/// One way to get there with metro, bus and train.
class Ride {
  const Ride({
    required this.parts,
    required this.leave,
    required this.arrive,
    this.changes = 0,
    this.walkMetres = 0,
    this.price,
    this.currency = '',
    this.from = '',
  });

  factory Ride.of(YfRide r, {String from = ''}) => Ride(
    from: from,
    leave: r.leave,
    arrive: r.arrive,
    changes: r.changes,
    walkMetres: r.walkMetres,
    price: r.price,
    currency: r.currency,
    parts: [
      for (final p in r.parts)
        RidePart(
          by: p.by,
          leave: p.leave,
          arrive: p.arrive,
          planLeave: p.leave,
          planArrive: p.arrive,
          metres: p.metres,
          line: pointsOf(p.line),
          vehicle: p.vehicle,
          sign: p.sign,
          about: p.about,
          last: p.last,
          door: p.door,
          stops: [
            for (final s in p.stops)
              RideStop(
                id: s.id,
                name: s.name,
                platform: s.platform,
                at: (s.lon, s.lat),
                come: s.come,
                go: s.go,
                planCome: s.come,
                planGo: s.go,
              ),
          ],
        ),
    ],
  );

  Map<String, Object?> toJson() => {
    'parts': [for (final p in parts) p.toJson()],
    'leave': leave,
    'arrive': arrive,
    'changes': changes,
    'walk': walkMetres,
    'price': price,
    'currency': currency,
    'from': from,
  };
  factory Ride.fromJson(Map j) => Ride(
    parts: [for (final p in j['parts'] as List) RidePart.fromJson(p as Map)],
    leave: j['leave'] as int,
    arrive: j['arrive'] as int,
    changes: j['changes'] as int,
    walkMetres: (j['walk'] as num).toDouble(),
    price: (j['price'] as num?)?.toDouble(),
    currency: j['currency'] as String,
    from: j['from'] as String,
  );

  final List<RidePart> parts;
  final int leave, arrive;
  final int changes;
  final double walkMetres;

  /// Only where the fare is public.
  final double? price;
  final String currency;

  /// Who said it: empty for a saved timetable.
  final String from;

  int get seconds => arrive - leave;
  Iterable<RidePart> get rides => parts.where((p) => p.rides);
  double get metres => parts.fold(0, (s, p) => s + p.metres);
  bool get live => rides.any((p) => p.live);
  bool get cancelled => rides.any((p) => p.cancelled);

  /// Only the lines are known here, and no timetable: its minutes are worked out.
  bool get guessed => from == RideFinder.byLines;

  /// It comes only every so often, so its minutes are not real.
  bool get rough => rides.any((p) => p.about > 0);

  Ride withPrice(double p, String currency) => Ride(
    parts: parts,
    leave: leave,
    arrive: arrive,
    changes: changes,
    walkMetres: walkMetres,
    price: p,
    currency: currency,
    from: from,
  );
}

/// What is asked for metro, bus and train.
class RideAsk {
  const RideAsk({
    required this.from,
    required this.to,
    required this.when,
    this.arriveBy = false,
    this.care = YfCare.time,
    this.firstByBike = false,
    this.lastByBike = false,
    this.without = const [],
    this.wheels = false,
  });
  final Point from, to;
  final int when;
  final bool arriveBy;
  final YfCare care;
  final bool firstByBike, lastByBike;
  final List<YfClass> without;
  final bool wheels;
}

/// Something that leaves a stop soon.
class Departure {
  const Departure({
    required this.vehicle,
    required this.sign,
    required this.when,
    this.plan = 0,
    this.stop = '',
    this.platform = '',
    this.live = false,
    this.about = 0,
    this.first = false,
    this.last = false,
    this.cancelled = false,
  });
  final YfRideVehicle vehicle;
  final String sign, stop, platform;
  final int when, plan, about;
  final bool live, first, last, cancelled;
}

/// A station near you with what leaves there.
class Board {
  const Board({
    required this.id,
    required this.name,
    required this.at,
    required this.metres,
    required this.leaves,
    this.from = '',
  });
  final String id, name, from;
  final Point at;
  final double metres;
  final List<Departure> leaves;
}

/// The timetables of all saved regions, null without one.
final timesProvider = FutureProvider<YfTimes?>((ref) async {
  final files = [
    for (final r in ref.watch(regionsProvider))
      if (r.parts.containsKey(Part.times)) r.file(Part.times),
  ];
  if (files.isEmpty) return null;
  try {
    return await YfTimes.open(files: files);
  } on YfError catch (e) {
    Log.warn('times', e.code);
    return null;
  }
});

/// The metro lines of the world by the open map, which comes inside the app (`assets/metro/world.yft`, made by `yfgo-world
/// metro`). For cities that publish no timetable: the stations are right, the minutes are worked out.
final linesProvider = FutureProvider<YfTimes?>((ref) async {
  try {
    final data = await rootBundle.load('assets/metro/world.yft');
    final f = File('${Folder.folder('small').path}/metro.yft');
    if (!await f.exists() || await f.length() != data.lengthInBytes) {
      await Folder.write(f, Uint8List.sublistView(data));
    }
    return await YfTimes.open(files: [f.path]);
  } on Object catch (e) {
    Log.warn('times', e);
    return null;
  }
});

final rideFinderProvider = Provider<RideFinder>(RideFinder.new);

/// Finds rides: Transitous with live times when there is internet, and saved timetables when not or when it knows nothing.
class RideFinder {
  RideFinder(this.ref);
  final Ref ref;

  static const transitous = 'Transitous';

  /// Who said it when only the lines of the map are known, and no timetable.
  static const byLines = 'OpenStreetMap';

  RideAsk ask(Point from, Point to, {int? when, bool arriveBy = false, bool wheels = false}) {
    final s = ref.read(settingsProvider.notifier);
    return RideAsk(
      from: from,
      to: to,
      when: when ?? Clock.unix,
      arriveBy: arriveBy,
      care: YfCare.values.asNameMap()[s.get(careSetting)] ?? YfCare.time,
      firstByBike: s.get(bikeFirst),
      lastByBike: s.get(bikeLast),
      without: [for (final n in s.get(withoutSetting)) ?YfClass.values.asNameMap()[n]],
      wheels: wheels,
    );
  }

  /// Several good answers, the best one first. Throws an [AppFailure]: `no-times` when nobody knows a timetable here.
  Future<List<Ride>> find(RideAsk a, YfStop stop) async {
    final saved = _saved(a, stop);
    // What is saved is there at once. The net has two seconds more to be better: it knows delays.
    final offline = ref.read(settingsProvider.notifier).get(onlyOffline);
    List<Ride> own = const [];
    Object? why;
    try {
      own = await saved;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) rethrow;
      why = e;
    }
    if (offline) {
      final l = await _withLines(own, a, stop);
      if (l.isNotEmpty) return l;
      throw _none(offline: true);
    }
    try {
      final far = this.far(a);
      final l = own.isEmpty ? await far : await far.timeout(const Duration(seconds: 3), onTimeout: () => const []);
      if (stop.stopped()) throw AppFailure.of(const YfError(code: 'stopped', text: ''));
      if (l.isNotEmpty) return await _withLines(l, a, stop);
    } on AppFailure catch (e) {
      if (e.stopped) rethrow;
      why = e;
    } on Object catch (e) {
      Log.warn('transit', e.runtimeType); // an answer of another kind than the documented one
    }
    own = await _withLines(own, a, stop);
    if (own.isNotEmpty) return own;
    if (why is AppFailure && (why.code == 'net' || why.code == 'slow')) throw why;
    throw _none(offline: false);
  }

  static AppFailure _none({required bool offline}) => offline
      ? AppFailure('no-times', w('No timetable is saved here, and "Only offline" is on.'))
      : AppFailure('no-times', w('Nobody publishes a timetable for this way that yfgo can read.'));

  /// Adds the ways by metro that no timetable has, when nobody who has one goes by metro here and they are worth it.
  Future<List<Ride>> _withLines(List<Ride> known, RideAsk a, YfStop stop) async {
    if (known.any((r) => r.rides.any((p) => p.vehicle!.class_ == YfClass.metro))) return known;
    final List<Ride> l;
    try {
      l = await _plan(await ref.sure(linesProvider.future), a, stop, from: byLines);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) rethrow;
      return known;
    }
    final best = known.isEmpty ? null : known.map((r) => r.seconds).reduce(math.min);
    // Nobody walks an hour to a train that somebody else has a bus for.
    final good = [
      for (final r in l)
        if (r.rides.isNotEmpty && r.walkMetres < 6000 && (best == null || r.seconds < best * 1.1)) r,
    ];
    return good.isEmpty ? known : sorted([...known, ...good.take(3)], a.care);
  }

  Future<List<Ride>> _saved(RideAsk a, YfStop stop) async => _plan(await ref.sure(timesProvider.future), a, stop);

  Future<List<Ride>> _plan(YfTimes? times, RideAsk a, YfStop stop, {String from = ''}) async {
    if (times == null) return const [];
    final q = YfRideAsk(
      from: a.from,
      to: a.to,
      when: a.when,
      arriveBy: a.arriveBy,
      care: a.care,
      firstByBike: a.firstByBike,
      lastByBike: a.lastByBike,
      without: a.without,
      wheels: a.wheels,
    );
    final roads = (await ref.read(engineProvider.future)).roads;
    try {
      final l = roads == null ? await times.plan(ask: q) : await times.planOn(ask: q, roads: roads, stop: stop);
      final fares = await Fares.open();
      return [for (final r in l) await doors(fares.price(Ride.of(r, from: from)), a.from, a.to)];
    } on YfError catch (e) {
      throw AppFailure.of(e);
    }
  }

  static String _iso(int unix) =>
      '${DateTime.fromMillisecondsSinceEpoch(unix * 1000, isUtc: true).toIso8601String().substring(0, 19)}Z';

  /// Modes of Transitous for the kinds that are left.
  static String modes(List<YfClass> without) {
    if (without.isEmpty) return 'TRANSIT';
    const all = {
      YfClass.tram: ['TRAM'],
      YfClass.metro: ['SUBWAY', 'METRO', 'SUBURBAN'],
      YfClass.train: [
        'HIGHSPEED_RAIL', 'LONG_DISTANCE', 'NIGHT_RAIL', 'REGIONAL_FAST_RAIL', 'REGIONAL_RAIL', //
      ],
      YfClass.bus: ['BUS', 'COACH'],
      YfClass.ferry: ['FERRY'],
      YfClass.cable: ['FUNICULAR', 'AERIAL_LIFT'],
      YfClass.other: ['AIRPLANE', 'OTHER'],
    };
    return [
      for (final e in all.entries)
        if (!without.contains(e.key)) ...e.value,
    ].join(',');
  }

  /// https://transitous.org/api/, the interface of MOTIS.
  static Uri planUri(RideAsk a) {
    String p(Point x) => '${x.$2.toStringAsFixed(5)},${x.$1.toStringAsFixed(5)}';
    return Uri.https('api.transitous.org', '/api/v1/plan', {
      'fromPlace': p(a.from),
      'toPlace': p(a.to),
      'time': _iso(a.when),
      if (a.arriveBy) 'arriveBy': 'true',
      'transitModes': modes(a.without),
      if (a.firstByBike) 'preTransitModes': 'WALK,BIKE',
      if (a.lastByBike) 'postTransitModes': 'WALK,BIKE',
      if (a.wheels) 'pedestrianProfile': 'WHEELCHAIR',
      'withFares': 'true',
      'numItineraries': '5',
    });
  }

  Future<List<Ride>> far(RideAsk a) async {
    final r = await ref
        .read(clientProvider)
        .get(planUri(a), why: Why.transit, keep: const Duration(seconds: 45), limit: const Duration(seconds: 15));
    if (r.status == 404 || r.status == 400) return const [];
    if (r.status != 200) throw AppFailure('net', w('Transitous does not answer now. Try again in a moment.'));
    return sorted([for (final x in readPlan(r.json)) await doors(x, a.from, a.to)], a.care);
  }

  /// The entrance and the exit that are nearest to where the person comes from and goes to, by the gates of the saved map. A
  /// gate that somebody named already stays.
  Future<Ride> doors(Ride r, Point from, Point to) async {
    if (r.rides.isEmpty) return r;
    // Nobody waits for the names of the gates: where they are not here yet, the next question has them.
    final index = await ref.read(areaOnlineProvider).best(from, whole: true, wait: const Duration(milliseconds: 1500));
    if (index == null) return r;
    final parts = [...r.parts];
    Future<void> door(int i, RideStop at, Point toward) async {
      if (i < 0 || i >= parts.length || parts[i].rides || parts[i].door.isNotEmpty) return;
      final l = await index.near(
        lon: at.at.$1,
        lat: at.at.$2,
        only: const YfFilter(flags: [], open: false, kinds: ['metro_gate']),
        within: 350,
        most: 24,
        when: Clock.unix,
      );
      YfPlace? best;
      var least = double.infinity;
      for (final n in l) {
        if (n.place.name.isEmpty) continue;
        final d = metresBetween((n.place.lon, n.place.lat), toward);
        if (d < least) {
          least = d;
          best = n.place;
        }
      }
      if (best == null) return;
      final name = gateName(best.name);
      parts[i] = parts[i].withDoor(best.flags.contains('wheelchair') ? w('{gate} (no steps)', {'gate': name}) : name);
    }

    final first = parts.indexWhere((p) => p.rides), last = parts.lastIndexWhere((p) => p.rides);
    // A bus stop beside a station has no gates.
    bool gates(RidePart p) => p.vehicle!.class_ == YfClass.metro || p.vehicle!.class_ == YfClass.train;
    if (gates(parts[first])) await door(first - 1, parts[first].stops.first, from);
    if (gates(parts[last])) await door(last + 1, parts[last].stops.last, to);
    return Ride(
      parts: parts,
      leave: r.leave,
      arrive: r.arrive,
      changes: r.changes,
      walkMetres: r.walkMetres,
      price: r.price,
      currency: r.currency,
      from: r.from,
    );
  }

  /// "Rajiv Chowk Metro Gate No 6" is 6, and an exit without a number keeps its name.
  static String gateName(String name) =>
      RegExp(
        r'(?:gate|exit|entrance|entry|ausgang|sortie|salida)\s*(?:no\.?|number|#)?\s*([A-Z]?\d+[A-Z]?)\b',
        caseSensitive: false,
      ).firstMatch(name)?[1] ??
      name;

  /// The best first, by what the person cares for.
  static List<Ride> sorted(List<Ride> l, YfCare care) {
    num key(Ride r) => switch (care) {
      YfCare.time => r.arrive,
      YfCare.changes => r.changes * 100000 + r.seconds / 100,
      YfCare.walking => r.walkMetres,
      YfCare.price => r.price ?? double.infinity,
    };
    return [...l]..sort((a, b) {
      if (a.cancelled != b.cancelled) return a.cancelled ? 1 : -1;
      final c = key(a).compareTo(key(b));
      return c != 0 ? c : a.arrive.compareTo(b.arrive);
    });
  }

  static int _t(Object? s) => s is String ? (DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0) ~/ 1000 : 0;

  static YfClass classOf(String mode) => switch (mode) {
    'TRAM' => YfClass.tram,
    'SUBWAY' || 'METRO' || 'SUBURBAN' => YfClass.metro,
    'BUS' || 'COACH' => YfClass.bus,
    'FERRY' => YfClass.ferry,
    'FUNICULAR' || 'AERIAL_LIFT' || 'AREAL_LIFT' || 'CABLE_CAR' => YfClass.cable,
    'RAIL' ||
    'HIGHSPEED_RAIL' ||
    'LONG_DISTANCE' ||
    'NIGHT_RAIL' ||
    'REGIONAL_FAST_RAIL' ||
    'REGIONAL_RAIL' => YfClass.train,
    _ => YfClass.other,
  };

  static YfRideVehicle _vehicle(Map l, YfClass c) => YfRideVehicle(
    line: (l['displayName'] ?? l['routeShortName'] ?? '') as String,
    long: (l['routeLongName'] ?? '') as String,
    colour: int.tryParse((l['routeColor'] as String? ?? '').replaceAll('#', ''), radix: 16),
    class_: c,
    agency: l['agencyName'] as String? ?? '',
  );

  static RideStop _stop(Map p) => RideStop(
    id: p['stopId'] as String? ?? '',
    name: p['name'] as String? ?? '',
    platform: (p['track'] ?? p['scheduledTrack'] ?? '') as String,
    at: ((p['lon'] as num).toDouble(), (p['lat'] as num).toDouble()),
    come: _t(p['arrival']),
    go: _t(p['departure']),
    planCome: _t(p['scheduledArrival']),
    planGo: _t(p['scheduledDeparture']),
    cancelled: p['cancelled'] == true,
  );

  static List<Ride> readPlan(Object? json) {
    final out = <Ride>[];
    for (final it in ((json as Map)['itineraries'] as List? ?? const []).cast<Map>()) {
      final parts = <RidePart>[];
      for (final l in (it['legs'] as List).cast<Map>()) {
        final mode = l['mode'] as String? ?? '';
        final foot = mode == 'WALK', wheel = mode == 'BIKE' || mode == 'RENTAL';
        final own = foot || wheel || mode == 'CAR';
        final g = l['legGeometry'] as Map?;
        final line = g == null
            ? const <Point>[]
            : unpackLine(g['points'] as String? ?? '', places: g['precision'] as int? ?? 7);
        final from = _stop(l['from'] as Map), to = _stop(l['to'] as Map);
        final start = _t(l['startTime']), end = _t(l['endTime']);
        parts.add(
          RidePart(
            by: own ? (wheel ? YfBy.bike : (foot ? YfBy.walk : YfBy.car)) : YfBy.transit,
            leave: start,
            arrive: end,
            planLeave: _t(l['scheduledStartTime']),
            planArrive: _t(l['scheduledEndTime']),
            live: l['realTime'] == true,
            metres: (l['distance'] as num?)?.toDouble() ?? _long(line),
            line: line.length > 1 ? line : [from.at, to.at],
            vehicle: own ? null : _vehicle(l, classOf(mode)),
            sign: l['headsign'] as String? ?? '',
            stops: own
                ? const []
                : [from, for (final s in (l['intermediateStops'] as List? ?? const [])) _stop(s as Map), to],
            cancelled: l['cancelled'] == true,
            news: [
              for (final n in (l['alerts'] as List? ?? const []).cast<Map>())
                if ((n['headerText'] as String? ?? '').isNotEmpty) n['headerText'] as String,
            ],
          ),
        );
      }
      if (!parts.any((p) => p.rides)) continue;
      final (price, money) = _fare(it);
      out.add(
        Ride(
          parts: parts,
          leave: _t(it['startTime']),
          arrive: _t(it['endTime']),
          changes: it['transfers'] as int? ?? parts.where((p) => p.rides).length - 1,
          walkMetres: parts.where((p) => p.by == YfBy.walk).fold(0, (s, p) => s + p.metres),
          price: price,
          currency: money,
          from: transitous,
        ),
      );
    }
    return out;
  }

  static double _long(List<Point> l) {
    var m = 0.0;
    for (var i = 1; i < l.length; i++) {
      m += metresBetween(l[i - 1], l[i]);
    }
    return m;
  }

  /// The cheapest ticket for each part, added up. Null when one of them is not told.
  static (double?, String) _fare(Map it) {
    final all = it['fareTransfers'] as List?;
    if (all == null || all.isEmpty) return (null, '');
    var sum = 0.0, money = '';
    for (final t in all.cast<Map>()) {
      for (final leg in (t['effectiveFareLegProducts'] as List? ?? const [])) {
        // A list of ways to pay for this part, each a list of products in newer versions.
        double? best;
        for (final p in (leg as List).expand((x) => x is List ? x : [x]).cast<Map>()) {
          final v = (p['amount'] as num?)?.toDouble();
          if (v == null) continue;
          money = p['currency'] as String? ?? money;
          if (best == null || v < best) best = v;
        }
        if (best == null) return (null, '');
        sum += best;
      }
    }
    return money.isEmpty ? (null, '') : (sum, money);
  }

  // What leaves near you.

  /// Stations around a place with what leaves there next, the nearest first.
  Future<List<Board>> boards(Point at, {int? when, double within = 1200, int most = 5}) async {
    final t = when ?? Clock.unix;
    final times = await ref.sure(timesProvider.future);
    final own = <Board>[];
    if (times != null) {
      for (final s in (await times.around(at: at, metres: within)).take(most)) {
        own.add(await _board(times, s, t));
      }
    }
    if (ref.read(settingsProvider.notifier).get(onlyOffline)) return own;
    try {
      final far = await farBoards(at, t, within, most);
      if (far.isNotEmpty) return far;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      Log.say('transit', e.code);
      if (own.isEmpty) rethrow;
    }
    return own;
  }

  Future<Board> _board(YfTimes times, YfStation s, int when) async => Board(
    id: s.id,
    name: s.name,
    at: (s.lon, s.lat),
    metres: s.metres,
    leaves: [
      for (final l in await times.board(stop: s.id, when: when))
        Departure(
          vehicle: l.vehicle,
          sign: l.sign,
          when: l.when,
          plan: l.when,
          stop: l.stop,
          platform: l.platform,
          about: l.about,
          first: l.first,
          last: l.last,
        ),
    ],
  );

  static Uri stopsUri(Point at, double within) {
    final n = goFrom(at, 0, within),
        e = goFrom(at, 90, within),
        s = goFrom(at, 180, within),
        o = goFrom(at, 270, within);
    String p(double lat, double lon) => '${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
    return Uri.https('api.transitous.org', '/api/v1/map/stops', {'min': p(s.$2, o.$1), 'max': p(n.$2, e.$1)});
  }

  static Uri timesUri(String stop, int when) =>
      Uri.https('api.transitous.org', '/api/v1/stoptimes', {'stopId': stop, 'time': _iso(when), 'n': '24'});

  Future<List<Board>> farBoards(Point at, int when, double within, int most) async {
    final client = ref.read(clientProvider);
    final a = await client.get(stopsUri(at, within), why: Why.transit, keep: const Duration(days: 7));
    if (a.status != 200) return const [];
    // Platforms of one station have its name. The nearest of them stands for it.
    final near = [for (final s in (a.json! as List).cast<Map>()) _stop(s)]
      ..sort((x, y) => metresBetween(at, x.at).compareTo(metresBetween(at, y.at)));
    final seen = <String>{}, out = <Board>[];
    for (final s in near) {
      final d = metresBetween(at, s.at);
      if (s.id.isEmpty || d > within || out.length >= most || !seen.add(s.name)) continue;
      final b = await client.get(timesUri(s.id, when), why: Why.transit, keep: const Duration(seconds: 30));
      if (b.status != 200) continue;
      final l = readBoard(b.json);
      if (l.isNotEmpty) out.add(Board(id: s.id, name: s.name, at: s.at, metres: d, leaves: l, from: transitous));
    }
    return out;
  }

  static List<Departure> readBoard(Object? json) => [
    for (final t in ((json as Map)['stopTimes'] as List? ?? const []).cast<Map>())
      if (_stop(t['place'] as Map) case final s when s.go > 0)
        Departure(
          vehicle: _vehicle(t, classOf(t['mode'] as String? ?? '')),
          sign: t['headsign'] as String? ?? '',
          when: s.go,
          plan: s.planGo,
          stop: s.name,
          platform: s.platform,
          live: t['realTime'] == true,
          cancelled: t['cancelled'] == true || s.cancelled,
        ),
  ];
}

/// The public fares of cities that no timetable has, from `assets/fares.json`. Anyone can improve that file.
class Fares {
  Fares(this.list);
  final List<Map> list;
  static Fares? _all;

  static Future<Fares> open() async => _all ??= Fares(
    ((jsonDecode(await rootBundle.loadString('assets/fares.json')) as Map)['transit'] as List).cast<Map>(),
  );

  /// The price of a ride, when all its parts are with one operator of the list. A price of the timetable itself wins.
  Ride price(Ride r) {
    if (r.price != null) return r;
    final rides = r.rides.toList();
    if (rides.isEmpty) return r;
    for (final f in list) {
      final names = (f['agency'] as List).cast<String>(), kind = f['class'] as String;
      if (!rides.every((p) => p.vehicle!.class_.name == kind && names.any(p.vehicle!.agency.contains))) continue;
      final km = rides.fold(0.0, (s, p) => s + _long(p.line)) / 1000;
      final sunday = f['sunday'] as List?;
      final table = (sunday != null && moment(r.leave).weekday == DateTime.sunday ? sunday : f['km'] as List)
          .cast<List>();
      for (final row in table) {
        if (row[0] == null || km <= (row[0] as num))
          return r.withPrice((row[1] as num).toDouble(), f['currency'] as String);
      }
    }
    return r;
  }

  static double _long(List<Point> l) => RideFinder._long(l);
}
