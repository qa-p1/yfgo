import 'bridge/api/search.dart';
import 'point.dart';
import 'words/words.dart';

/// A place as pages hand it to each other: from the index, from a tap on the map, from a link, or your own.
class Spot {
  const Spot({
    required this.at,
    this.name = '',
    this.kind = 'place',
    this.id,
    this.names = const {},
    this.about,
    this.street = '',
    this.area = '',
    this.note = '',
    this.source = '',
  });

  factory Spot.of(YfPlace p) => Spot(
    at: (p.lon, p.lat),
    name: p.name,
    kind: p.kind,
    id: p.id,
    names: {for (final (l, n) in p.names) l: n},
    about: p,
    street: p.house.isEmpty ? p.street : yfDoor(house: p.house, street: p.street, lon: p.lon, lat: p.lat),
    area: p.area,
    source: p.source,
  );

  factory Spot.fromJson(Map<String, Object?> j) => Spot(
    at: ((j['lon']! as num).toDouble(), (j['lat']! as num).toDouble()),
    name: j['name'] as String? ?? '',
    kind: j['kind'] as String? ?? 'place',
    id: j['place'] as int?,
    names: (j['names'] as Map?)?.cast<String, String>() ?? const {},
    street: j['street'] as String? ?? '',
    area: j['area'] as String? ?? '',
    note: j['note'] as String? ?? '',
    source: j['source'] as String? ?? '',
  );

  final Point at;

  /// Empty for a point on the map without a name.
  final String name;

  /// Of `assets/kinds.json`.
  final String kind;

  /// Its number in the index. Ask the index for all facts with it and [at].
  final int? id;
  final Map<String, String> names;

  /// All facts, when they are known already.
  final YfPlace? about;
  final String street, area, note;

  /// `openstreetmap`, `overture`, `you`, `link` and so on.
  final String source;

  /// The name in the person's language.
  String get title =>
      names[Words.language] ?? (name.isNotEmpty ? name : (street.isNotEmpty ? street : w('A place on the map')));

  Map<String, Object?> toJson() => {
    'lon': at.$1,
    'lat': at.$2,
    'name': name,
    'kind': kind,
    'place': ?id,
    if (names.isNotEmpty) 'names': names,
    if (street.isNotEmpty) 'street': street,
    if (area.isNotEmpty) 'area': area,
    if (note.isNotEmpty) 'note': note,
    if (source.isNotEmpty) 'source': source,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Spot &&
          other.id == id &&
          other.at == at &&
          other.name == name &&
          other.kind == kind &&
          (other.about == null) == (about == null) &&
          other.about?.wikidata == about?.wikidata;
  @override
  int get hashCode => Object.hash(id, at, name, kind, about == null);

  /// The same place: the same number, or the same name within 60 m.
  bool same(Spot o) => (id != null && id == o.id) || (name == o.name && metresBetween(at, o.at) < 60);
}
