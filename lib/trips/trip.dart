import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/hours.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../world/area_online.dart';
import '../world/regions.dart';

/// A trip. Rows of `Table.trips` have `is`: `trip` for the trip itself, and `stop`, `pay`, `book`, `file` or `pack` with `trip` set to
/// its id for what is in it. Each thing is a row of its own, so two people who change a plan at the same time lose nothing.
///
/// The trip has `name`, `first` (days since 1970 in the calendar there), `days`, `where` (a spot), `titles` and `begins` (by day),
/// `people`, `money`, and for `lib/world/keep.dart` also `start`, `end` and `stops`.
class Trip {
  Trip(this.row);
  final Row row;
  String get id => row.id;
  String get name => row['name'] as String? ?? '';
  int get first => (row['first'] as num?)?.toInt() ?? Clock.unix ~/ 86400;
  int get days => ((row['days'] as num?)?.toInt() ?? 1).clamp(1, 60);
  Spot get where => Spot.fromJson((row['where']! as Map).cast<String, Object?>());
  List<String> get people => (row['people'] as List?)?.whereType<String>().toList() ?? const [];

  /// The money that sums are shown in, three letters, empty for that of the country.
  String get money => row['money'] as String? ?? '';
  String get note => row['note'] as String? ?? '';
  String get shared => row['shared'] as String? ?? '';

  String title(int day) => (row['titles'] as Map?)?['$day'] as String? ?? '';

  /// Minutes of the day at which a day begins.
  int begins(int day) => ((row['begins'] as Map?)?['$day'] as num?)?.toInt() ?? 9 * 60 + 30;

  /// Midnight there of one of its days, Unix seconds.
  int midnight(int day) {
    final noon = (first + day) * 86400 + 43200;
    return (first + day) * 86400 - OpenHours.zone(where.at.$1, where.at.$2, noon);
  }

  /// Which of its days it is now, null before and after.
  int? get today {
    for (var d = 0; d < days; d++) {
      final m = midnight(d);
      if (Clock.unix >= m && Clock.unix < m + 86400) return d;
    }
    return null;
  }

  bool get over => Clock.unix >= midnight(days - 1) + 86400;
}

/// A place in a trip: `day`, `at` (its place in the day), `spot`, `stay` (minutes), and when they are wanted `time` (minutes of the day at which
/// one has to be there), `by` (a name of `Travel`), `note` and `hours` (as OpenStreetMap writes them).
class TripStop {
  TripStop(this.row) : spot = Spot.fromJson((row['spot']! as Map).cast<String, Object?>());
  final Row row;
  final Spot spot;
  String get id => row.id;
  int get day => (row['day'] as num?)?.toInt() ?? 0;
  double get at => (row['at'] as num?)?.toDouble() ?? 0;
  int get stay => (row['stay'] as num?)?.toInt() ?? stayOf(spot.kind);
  int? get time => (row['time'] as num?)?.toInt();
  String get by => row['by'] as String? ?? '';
  String get note => row['note'] as String? ?? '';
  String get hours => row['hours'] as String? ?? '';
}

/// How long people mostly stay, in minutes. A first guess that the person changes with one tap.
int stayOf(String kind) => switch (kind) {
  'zoo' || 'theme_park' => 180,
  'museum' || 'fort' || 'beach' => 90,
  'park' || 'nature_reserve' || 'gallery' || 'market' || 'mall' || 'restaurant' || 'island' => 60,
  'garden' || 'sight' || 'ruins' || 'waterfall' || 'cave' || 'bar' => 45,
  'cafe' || 'tea' || 'temple' || 'mosque' || 'gurdwara' || 'church' || 'synagogue' || 'worship' || 'monument' => 30,
  'viewpoint' || 'fast_food' || 'ice_cream' || 'bakery' || 'sweets' => 25,
  'theatre' || 'cinema' || 'stadium' => 150,
  'hotel' || 'hostel' || 'guest_house' => 20,
  _ => 30,
};

final _rows = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.trips));

/// All trips: those that come or go on first, the nearest one before the others, then the ones that are over.
final tripsProvider = Provider<List<Trip>>((ref) {
  final l = [
    for (final r in ref.watch(_rows).value ?? const <Row>[])
      if (r['is'] == 'trip' && r['where'] is Map) Trip(r),
  ];
  final next = l.where((t) => !t.over).toList()..sort((a, b) => a.first.compareTo(b.first));
  final gone = l.where((t) => t.over).toList()..sort((a, b) => b.first.compareTo(a.first));
  return [...next, ...gone];
});

final tripProvider = Provider.autoDispose.family<Trip?, String>(
  (ref, id) => ref.watch(tripsProvider).where((t) => t.id == id).firstOrNull,
);

/// All places of a trip in their order.
final tripStops = Provider.autoDispose.family<List<TripStop>, String>(
  (ref, id) =>
      [
        for (final r in ref.watch(_rows).value ?? const <Row>[])
          if (r['is'] == 'stop' && r['trip'] == id && r['spot'] is Map) TripStop(r),
      ]..sort((a, b) {
        if (a.day != b.day) return a.day.compareTo(b.day);
        return a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id);
      }),
);

/// One place by its id, whichever trip it is of.
final stopProvider = Provider.autoDispose.family<TripStop?, String>((ref, id) {
  final r = (ref.watch(_rows).value ?? const <Row>[]).where((r) => r.id == id && r['spot'] is Map).firstOrNull;
  return r == null ? null : TripStop(r);
});

/// Other things of a trip: `pay`, `book`, `file`, `pack`.
final tripThings = Provider.autoDispose.family<List<Row>, (String, String)>(
  (ref, k) => [
    for (final r in ref.watch(_rows).value ?? const <Row>[])
      if (r['is'] == k.$2 && r['trip'] == k.$1) r,
  ],
);

final trips = Provider<Trips>(Trips.new);

/// Changes to trips. All of them can be undone for 30 days.
class Trips {
  Trips(this._ref);
  final Ref _ref;
  Db get _db => _ref.read(dbProvider);

  Future<String> make({required String name, required Spot where, required int first, required int days}) async {
    final id = Db.newId();
    await _put(id, {
      'is': 'trip',
      'name': name.trim().isEmpty ? where.title : name.trim(),
      'where': where.toJson(),
      'first': first,
      'days': days.clamp(1, 60),
    });
    return id;
  }

  Future<void> set(String id, Map<String, Object?> fields) async {
    final r = await _db.one(Table.trips, id);
    if (r == null || r.gone) return;
    await _put(id, {...r.body, ...fields}..removeWhere((_, v) => v == null || v == ''));
  }

  /// The name of a day and the minute at which it begins.
  Future<void> setDay(Trip t, int day, {required String title, required int begin}) {
    Map<String, Object?> one(String field, Object? value) =>
        {...?(t.row[field] as Map?)?.cast<String, Object?>(), '$day': value}..removeWhere((_, v) => v == '');
    return set(t.id, {'titles': one('titles', title), 'begins': one('begins', begin)});
  }

  /// Writes a trip together with what the maps that are saved before it need to know: when it is and where it goes.
  Future<void> _put(String id, Map<String, Object?> body) async {
    final t = Trip(Row(id, body));
    final stops = [
      for (final r in await _db.all(Table.trips))
        if (r['is'] == 'stop' && r['trip'] == id && r['spot'] is Map) TripStop(r).spot.at,
    ];
    await _db.put(Table.trips, {
      ...body,
      'start': t.midnight(0),
      'end': t.midnight(t.days - 1) + 86400,
      'stops': [
        for (final p in _apart([t.where.at, ...stops])) [p.$1, p.$2],
      ],
    }, id: id);
  }

  /// Places that lie within 5 km of another one need no circle of their own.
  static List<Point> _apart(List<Point> l) {
    final out = <Point>[];
    for (final p in l) {
      if (out.every((q) => metresBetween(p, q) > 5000)) out.add(p);
    }
    return out;
  }

  Future<void> _again(String trip) => set(trip, const {});

  Future<void> remove(String id) => _db.remove(Table.trips, id);

  /// Puts a place at the end of a day, or before the [before]th one. Its hours are kept with it, so the plan knows them without internet.
  Future<String> add(String trip, int day, Spot spot, {int? stay, int? time, int? before, String note = ''}) async {
    final about = spot.about ?? await _facts(spot);
    final l = _ref.read(tripStops(trip)).where((s) => s.day == day).toList();
    final i = (before ?? l.length).clamp(0, l.length);
    final a = i == 0 ? (l.isEmpty ? 0.0 : l.first.at - 2) : l[i - 1].at, b = i == l.length ? a + 2 : l[i].at;
    final id = await _db.put(
      Table.trips,
      {
        'is': 'stop',
        'trip': trip,
        'day': day,
        'at': (a + b) / 2,
        'spot': (about == null ? spot : Spot.of(about)).toJson(),
        'stay': ?stay,
        'time': ?time,
        if (note.isNotEmpty) 'note': note,
        if (about != null && about.hours.isNotEmpty) 'hours': about.hours,
      },
      lon: spot.at.$1,
      lat: spot.at.$2,
    );
    await _again(trip);
    return id;
  }

  Future<YfPlace?> _facts(Spot s) async {
    if (s.id == null) return null;
    try {
      final index = await _ref.read(areaOnlineProvider).best(s.at);
      return await index?.place(id: s.id!, lon: s.at.$1, lat: s.at.$2);
    } on Object {
      return null; // the plan says then that the hours are not known
    }
  }

  Future<void> setStop(TripStop s, Map<String, Object?> fields) async {
    final r = await _db.one(Table.trips, s.id);
    if (r == null || r.gone) return;
    await _db.put(
      Table.trips,
      {...r.body, ...fields}..removeWhere((_, v) => v == null || v == ''),
      id: s.id,
      lon: r.lon,
      lat: r.lat,
    );
  }

  Future<void> removeStop(TripStop s) async {
    await _db.remove(Table.trips, s.id);
    await _again('${s.row['trip']}');
  }

  /// Brings back a place that was taken out.
  Future<void> bring(TripStop s) async {
    await _db.put(Table.trips, s.row.body, id: s.id, lon: s.row.lon, lat: s.row.lat);
    await _again('${s.row['trip']}');
  }

  /// Writes the order of a day. Only what moved is written.
  Future<void> order(List<TripStop> l) async {
    for (final (i, s) in l.indexed) {
      if (s.at != i + 1) await setStop(s, {'at': i + 1});
    }
  }

  Future<String> thing(String trip, String kind, Map<String, Object?> body, {String? id}) =>
      _db.put(Table.trips, {...body, 'is': kind, 'trip': trip}..removeWhere((_, v) => v == null || v == ''), id: id);

  Future<void> removeThing(String id) => _db.remove(Table.trips, id);
}

/// "Fri 25 Dec" of a day in days since 1970, in any zone.
String dayName(int day, {bool long = false}) {
  final d = DateTime.fromMillisecondsSinceEpoch(day * 86400000, isUtc: true);
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final names = [w('Mon'), w('Tue'), w('Wed'), w('Thu'), w('Fri'), w('Sat'), w('Sun')];
  return w(long ? '{weekday}, {day} {month} {year}' : '{weekday} {day} {month}', {
    'weekday': names[d.weekday - 1],
    'day': d.day,
    'month': w(months[d.month - 1]),
    'year': d.year,
  });
}
