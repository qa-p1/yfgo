import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/api/search.dart';
import 'clock.dart';
import 'db/db.dart';
import 'point.dart';
import 'quiet.dart';
import 'settings.dart';
import 'spot.dart';
import 'words/words.dart';

/// Whether yfgo may learn from what you open, search and save. Off: nothing new is kept and the order of results is the same
/// for everybody.
const learnSetting = Setting('learn.on', true);

/// "Never keep any": searches are not remembered.
const keepSearches = Setting('search.keep', true);

/// A place that is the person's own: saved, named, noted, rated. One row of `Table.places`. Everybody who changes one goes
/// through [YourPlaces], so a place has one row and nothing in it gets lost.
///
/// The body of a row: `spot` (as `Spot.toJson`), `own` (their word for it: "mum"), `saved`, `role` (`home`, `work`, `car` or empty),
/// `note`, `photos` (names of files in the folder `photos`), `rating` (0 to 5), `been`, `lists` (ids of `Table.lists`), `tags`.
/// Fields that a page does not know stay as they are.
class YourPlace {
  YourPlace(this.row) : spot = Spot.fromJson((row['spot']! as Map).cast<String, Object?>());
  final Row row;
  final Spot spot;

  String get id => row.id;
  String get own => row['own'] as String? ?? '';
  bool get saved => row['saved'] == true;
  String get role => row['role'] as String? ?? '';
  String get note => row['note'] as String? ?? '';
  List<String> get photos => (row['photos'] as List?)?.cast<String>() ?? const [];
  List<String> get lists => (row['lists'] as List?)?.cast<String>() ?? const [];
  List<String> get tags => (row['tags'] as List?)?.cast<String>() ?? const [];
  int get rating => (row['rating'] as num?)?.toInt() ?? 0;
  bool get been => row['been'] == true;

  /// What the person calls it, or its name.
  String get title => own.isNotEmpty ? own : spot.title;
}

/// All of them, read once and then again after every change.
final yourPlacesProvider = Provider<List<YourPlace>>((ref) {
  final rows = ref.watch(_places).value ?? const <Row>[];
  return [
    for (final r in rows)
      if (r['spot'] is Map) YourPlace(r),
  ];
});
final _places = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.places));

/// Yours at this spot, null when there is nothing.
final yourPlaceProvider = Provider.autoDispose.family<YourPlace?, Spot>(
  (ref, spot) => ref.watch(yourPlacesProvider).where((y) => y.spot.same(spot)).firstOrNull,
);

/// The one with a role: `home`, `work`, `car`.
final roleProvider = Provider.family<YourPlace?, String>(
  (ref, role) => ref.watch(yourPlacesProvider).where((y) => y.role == role).firstOrNull,
);

final yourPlaces = Provider<YourPlaces>((ref) => YourPlaces(ref));

/// Changes to them.
class YourPlaces {
  YourPlaces(this._ref);
  final Ref _ref;
  Db get _db => _ref.read(dbProvider);

  Future<YourPlace?> _find(Spot s) async {
    for (final r in await _db.all(Table.places)) {
      if (r['spot'] is Map && YourPlace(r).spot.same(s)) return YourPlace(r);
    }
    return null;
  }

  /// Sets some fields of the row of this place, and makes one when there is none. A row in which nothing is left goes. Gives
  /// its id, or null when it went. Changes wait for one another: two at the same moment would each write what they read, and
  /// the later one would undo the first.
  Future<String?> set(Spot spot, Map<String, Object?> fields) {
    final now = _last.then((_) => _set(spot, fields));
    _last = now.then((_) {}, onError: (_) {});
    return now;
  }

  Future<void> _last = Future.value();

  Future<String?> _set(Spot spot, Map<String, Object?> fields) async {
    final old = await _find(spot);
    final body = <String, Object?>{'spot': spot.toJson(), ...?old?.row.body, ...fields}
      ..removeWhere((_, v) => v == null || v == false || v == '' || v == 0 || (v is List && v.isEmpty));
    if (body.length == 1) {
      if (old != null) await _db.remove(Table.places, old.id);
      return null;
    }
    return _db.put(Table.places, body, id: old?.id, lon: spot.at.$1, lat: spot.at.$2);
  }

  /// Many at once, from another app: what is here stays and gets what is new. Gives how many were not here before.
  Future<int> bring(List<(Spot, Map<String, Object?>)> all) async {
    var fresh = 0;
    await _db.together(() async {
      // By a net of about 100 m, so that a thousand places need not be compared with a thousand others.
      (int, int) cell(Point p) => ((p.$1 * 1000).floor(), (p.$2 * 1000).floor());
      final here = <(int, int), List<(String, Spot, Map<String, Object?>)>>{};
      for (final r in await _db.all(Table.places)) {
        if (r['spot'] is Map) (here[cell(YourPlace(r).spot.at)] ??= []).add((r.id, YourPlace(r).spot, r.body));
      }
      for (final (spot, fields) in all) {
        final (x, y) = cell(spot.at);
        final old = [
          for (var i = -1; i <= 1; i++)
            for (var j = -1; j <= 1; j++) ...?here[(x + i, y + j)],
        ].where((o) => o.$2.same(spot)).firstOrNull;
        final was = old?.$3 ?? const <String, Object?>{};
        final body = <String, Object?>{
          'spot': spot.toJson(),
          ...fields,
          // What the person wrote here counts more than what comes.
          ...was,
          'lists': {...?(was['lists'] as List?), ...?(fields['lists'] as List?)}.toList(),
        }..removeWhere((_, v) => v == null || v == false || v == '' || v == 0 || (v is List && v.isEmpty));
        final id = await _db.put(Table.places, body, id: old?.$1, lon: spot.at.$1, lat: spot.at.$2, undo: old != null);
        if (old == null) fresh++;
        final l = here[cell(old?.$2.at ?? spot.at)] ??= [];
        l
          ..removeWhere((o) => o.$1 == id)
          ..add((id, old?.$2 ?? spot, body));
      }
    });
    return fresh;
  }

  /// Home, work and the car are at one place at a time.
  Future<void> role(Spot spot, String role) async {
    for (final r in await _db.all(Table.places)) {
      if (r['role'] == role && r['spot'] is Map && !YourPlace(r).spot.same(spot)) {
        await set(YourPlace(r).spot, {'role': null});
      }
    }
    await set(spot, {'role': role});
  }
}

/// Something that was searched or opened: words, or a place. One row of `Table.searches`.
class Recent {
  Recent(this.row) : spot = row['spot'] is Map ? Spot.fromJson((row['spot']! as Map).cast<String, Object?>()) : null;
  final Row row;
  final Spot? spot;
  String get id => row.id;
  String get words => row['words'] as String? ?? '';
  bool get pinned => row['pin'] == true;
  int get times => (row['times'] as num?)?.toInt() ?? 1;

  /// Unix seconds.
  int get last => (row['last'] as num?)?.toInt() ?? 0;
}

/// Pinned ones first, then the newest.
final recentsProvider = Provider<List<Recent>>((ref) {
  final l = [for (final r in ref.watch(_searches).value ?? const <Row>[]) Recent(r)];
  return l..sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.last.compareTo(a.last));
});
final _searches = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.searches));

final recents = Provider<Recents>((ref) => Recents(ref));

class Recents {
  Recents(this._ref);
  final Ref _ref;
  Db get _db => _ref.read(dbProvider);
  static const _most = 200;

  /// Remembers a place that was opened, or words that were searched, unless the person does not want that.
  Future<void> add({Spot? spot, String words = ''}) async {
    final s = _ref.read(settingsProvider.notifier);
    if (!s.get(keepSearches) || s.get(leaveNoTrace)) return;
    final all = [for (final r in await _db.all(Table.searches)) Recent(r)];
    final old = all
        .where((r) => spot != null ? r.spot?.same(spot) ?? false : r.words.toLowerCase() == words.toLowerCase())
        .where((r) => (r.spot == null) == (spot == null))
        .firstOrNull;
    await _db.put(
      Table.searches,
      {
        if (spot != null) 'spot': spot.toJson() else 'words': words,
        'times': (old?.times ?? 0) + 1,
        'last': Clock.unix,
        if (old?.pinned ?? false) 'pin': true,
      },
      id: old?.id,
      undo: false,
    );
    if (all.length > _most) {
      final free = all.where((r) => !r.pinned).toList()..sort((a, b) => a.last.compareTo(b.last));
      for (final r in free.take(all.length - _most)) {
        await _db.forget(Table.searches, id: r.id);
      }
    }
  }

  Future<void> pin(Recent r, bool on) =>
      _db.put(Table.searches, {...r.row.body, 'pin': on}, id: r.id, undo: false).then((_) {});

  /// One, or all that are not pinned. They are gone from the disk, too.
  Future<void> forget(Recent r) => _db.forget(Table.searches, id: r.id);
  Future<void> forgetAll() async {
    final keep = [
      for (final r in await _db.all(Table.searches))
        if (r['pin'] == true) r,
    ];
    await _db.forget(Table.searches);
    for (final r in keep) {
      await _db.put(Table.searches, r.body, id: r.id, undo: false);
    }
  }
}

/// What search needs to know of the person: own names first, then what is saved, then what was opened lately. Newer and more
/// often is worth more. It never leaves the device.
final yoursForSearch = Provider<List<YfYours>>((ref) {
  final learn = ref.watch(setting(learnSetting));
  YfYours of(Spot s, String name, double weight) =>
      YfYours(id: s.id ?? 0, name: name, lon: s.at.$1, lat: s.at.$2, weight: weight.clamp(0, 1).toDouble());
  final places = ref.watch(yourPlacesProvider);
  return [
    for (final y in places)
      if (y.role == 'home' || y.role == 'work') ...[
        of(y.spot, y.role, 1),
        if (w(y.role) != y.role) of(y.spot, w(y.role), 1),
      ],
    for (final y in places)
      of(y.spot, y.own.isNotEmpty ? y.own : (y.spot.id == null ? y.spot.title : ''), y.own.isNotEmpty ? 1 : 0.8),
    if (learn)
      for (final r in ref.watch(recentsProvider).take(100))
        if (r.spot case final s? when !places.any((y) => y.spot.same(s)))
          of(s, '', 0.65 * math.exp(-(Clock.unix - r.last) / (30 * 86400)) * (1 - math.exp(-r.times / 2))),
  ];
});

/// Metres from where the person is, null when that is not known.
double? metresFrom(Point? me, Point at) => me == null ? null : metresBetween(me, at);
