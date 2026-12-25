import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/api/search.dart';
import 'clock.dart';
import 'db/db.dart';
import 'point.dart';
import 'spot.dart';

/// Something the person said about the map. One row of `Table.shapes` with `is: fix`.
///
/// `what` is `add`, `tags`, `gone`, `road`, `note` or `here` (it is still there). `tags` are the new facts by their names in
/// OpenStreetMap. `text` is what OpenStreetMap is told, empty when it stays on this device. `note` is the number of the note there.
class Fix {
  Fix(this.row) : spot = Spot.fromJson((row['spot']! as Map).cast<String, Object?>());
  final Row row;
  final Spot spot;
  String get what => row['what'] as String? ?? 'note';
  Map<String, String> get tags => (row['tags'] as Map?)?.cast<String, String>() ?? const {};
  String get text => row['text'] as String? ?? '';
  int? get note => (row['note'] as num?)?.toInt();
  bool get solved => row['solved'] == true;
  int get when => (row['when'] as num?)?.toInt() ?? 0;

  /// It is meant for everybody and has not gone out yet.
  bool get waits => text.isNotEmpty && note == null;
}

final _rows = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.shapes));

/// The newest first.
final fixesProvider = Provider<List<Fix>>(
  (ref) => [
    for (final r in ref.watch(_rows).value ?? const <Row>[])
      if (r['is'] == 'fix' && r['spot'] is Map) Fix(r),
  ]..sort((a, b) => a.when == b.when ? b.row.changed.compareTo(a.row.changed) : b.when.compareTo(a.when)),
);

final fixes = Provider<Fixes>((ref) => Fixes(ref));

class Fixes {
  Fixes(this._ref);
  final Ref _ref;
  Db get _db => _ref.read(dbProvider);

  Future<Fix> keep(String what, Spot spot, {Map<String, String> tags = const {}, String text = ''}) async {
    final body = <String, Object?>{
      'is': 'fix',
      'what': what,
      'spot': spot.toJson(),
      'when': Clock.unix,
      if (tags.isNotEmpty) 'tags': tags,
      if (text.isNotEmpty) 'text': text,
    };
    final id = await _db.put(Table.shapes, body, lon: spot.at.$1, lat: spot.at.$2);
    return Fix(Row(id, body));
  }

  Future<void> change(Fix f, Map<String, Object?> fields) async {
    final now = await _db.one(Table.shapes, f.row.id);
    if (now == null || now.gone) return;
    await _db.put(
      Table.shapes,
      {...now.body, ...fields},
      id: f.row.id,
      lon: f.spot.at.$1,
      lat: f.spot.at.$2,
      undo: false,
    );
  }

  Future<void> drop(Fix f) => _db.remove(Table.shapes, f.row.id);
}

/// What the person said about this place, the newer word wins. Null when nothing.
({Map<String, String> tags, bool gone})? saidOf(List<Fix> all, Spot s) {
  final own = [
    for (final f in all)
      if (const {'tags', 'gone', 'here'}.contains(f.what) && f.spot.same(s)) f,
  ];
  if (own.isEmpty) return null;
  return (
    tags: {for (final f in own.reversed) ...f.tags},
    gone: own.where((f) => f.what != 'tags').firstOrNull?.what == 'gone',
  );
}

/// The place with the changes of the person, so that it is right on their own map at once.
Spot fixedSpot(Spot s, Map<String, String> tags) {
  final p = s.about;
  if (tags.isEmpty) return s;
  final at = switch ((double.tryParse(tags['lon'] ?? ''), double.tryParse(tags['lat'] ?? ''))) {
    (final double lon, final double lat) => (lon, lat),
    _ => s.at,
  };
  final name = tags['name'];
  return Spot(
    at: at,
    name: name ?? s.name,
    kind: s.kind,
    id: s.id,
    names: name == null ? s.names : const {},
    about: p == null ? null : fixedPlace(p, tags, at),
    street: s.street,
    area: s.area,
    note: s.note,
    source: s.source,
  );
}

YfPlace fixedPlace(YfPlace p, Map<String, String> t, Point at) => YfPlace(
  id: p.id,
  name: t['name'] ?? p.name,
  names: t.containsKey('name') ? const [] : p.names,
  kind: p.kind,
  icon: p.icon,
  group: p.group,
  lon: at.$1,
  lat: at.$2,
  known: p.known,
  flags: p.flags,
  area: p.area,
  street: p.street,
  house: p.house,
  postcode: p.postcode,
  phone: t['phone'] ?? p.phone,
  website: t['website'] ?? p.website,
  hours: t['opening_hours'] ?? p.hours,
  brand: p.brand,
  wikidata: p.wikidata,
  more: p.more,
  source: p.source,
  fromOverture: p.fromOverture,
);
