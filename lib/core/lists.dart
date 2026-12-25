import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import 'db/db.dart' hide Row;
import 'db/db.dart' as db show Row;
import 'point.dart';
import 'spot.dart';
import 'words/words.dart';
import 'yours.dart';

/// The faces that a list may have. The names are what is written in the row, so they stay as they are.
const listIcons = <String, IconData>{
  'heart': PhFill.heart,
  'star': PhFill.star,
  'flag': PhFill.flag,
  'fork': PhFill.forkKnife,
  'coffee': PhFill.coffee,
  'rain': PhFill.cloudRain,
  'sun': PhFill.sun,
  'tree': PhFill.tree,
  'bag': PhFill.shoppingBag,
  'camera': PhFill.camera,
  'child': PhFill.baby,
  'music': PhFill.musicNotes,
  'bike': PhFill.bicycle,
  'bed': PhFill.bed,
  'book': PhFill.bookOpen,
  'sparkle': PhFill.sparkle,
};

/// What a list that fills itself looks for among the places of the person.
class ListRule {
  const ListRule({this.kinds = const [], this.within = 0, this.rating = 0, this.been, this.tag = ''});
  factory ListRule.fromJson(Map<String, Object?> j) => ListRule(
    kinds: (j['kinds'] as List?)?.whereType<String>().toList() ?? const [],
    within: (j['within'] as num?)?.toDouble() ?? 0,
    rating: (j['rating'] as num?)?.toInt() ?? 0,
    been: j['been'] as bool?,
    tag: j['tag'] as String? ?? '',
  );
  final List<String> kinds;

  /// Metres from the person, 0 for everywhere.
  final double within;
  final int rating;

  /// Only where they were, only where they were not, or both when null.
  final bool? been;
  final String tag;

  Map<String, Object?> toJson() => {
    if (kinds.isNotEmpty) 'kinds': kinds,
    if (within > 0) 'within': within,
    if (rating > 0) 'rating': rating,
    'been': ?been,
    if (tag.isNotEmpty) 'tag': tag,
  };

  /// [groupOf] gives the group of a kind, so "food" takes restaurants and cafes alike.
  bool fits(YourPlace y, Point? me, {String Function(String kind)? groupOf}) {
    if (kinds.isNotEmpty && !kinds.contains(y.spot.kind) && !kinds.contains(groupOf?.call(y.spot.kind))) return false;
    if (rating > 0 && y.rating < rating) return false;
    if (been != null && y.been != been) return false;
    if (tag.isNotEmpty && !y.tags.any((t) => t.toLowerCase() == tag.toLowerCase())) return false;
    if (within > 0 && (me == null || metresBetween(me, y.spot.at) > within)) return false;
    return true;
  }
}

/// A list with a face. One row of `Table.lists`: `name`, `icon`, `colour`, `note`, `at` (its place among the lists) and `order` (ids of
/// its places as the person put them). With `rule` it fills itself from their places, with `ask` it is a question to search.
class PlaceList {
  PlaceList(this.row);
  final db.Row row;
  String get id => row.id;
  String get name => row['name'] as String? ?? '';
  String get icon => row['icon'] as String? ?? 'heart';
  String get colour => row['colour'] as String? ?? 'cobalt';
  String get note => row['note'] as String? ?? '';
  double get at => (row['at'] as num?)?.toDouble() ?? 0;
  List<String> get order => (row['order'] as List?)?.whereType<String>().toList() ?? const [];
  String get ask => row['ask'] as String? ?? '';
  ListRule? get rule => row['rule'] is Map ? ListRule.fromJson((row['rule']! as Map).cast<String, Object?>()) : null;

  /// The devices of friends that see it too, see `core/link`.
  String get shared => row['shared'] as String? ?? '';
  bool get smart => rule != null || ask.isNotEmpty;

  IconData get face => listIcons[icon] ?? PhFill.heart;
  YfSwatch get swatch => YfSwatch.values.where((s) => s.name == colour).firstOrNull ?? YfSwatch.cobalt;
}

final _lists = StreamProvider<List<db.Row>>((ref) => ref.watch(dbProvider).watch(Table.lists));

/// All lists in the order of the person.
final listsProvider = Provider<List<PlaceList>>(
  (ref) =>
      [for (final r in ref.watch(_lists).value ?? const <db.Row>[]) PlaceList(r)]
        ..sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id)),
);

/// The places of a list, in its order. New ones come first.
List<YourPlace> placesOf(PlaceList l, List<YourPlace> all, Point? me, {String Function(String kind)? groupOf}) {
  if (l.rule case final r?) {
    final some = [
      for (final y in all)
        if (r.fits(y, me, groupOf: groupOf)) y,
    ];
    if (me != null) some.sort((a, b) => metresBetween(me, a.spot.at).compareTo(metresBetween(me, b.spot.at)));
    return some;
  }
  final order = l.order;
  int at(YourPlace y) => order.indexOf(y.id);
  final some = [
    for (final y in all)
      if (y.lists.contains(l.id)) y,
  ];
  return some..sort((a, b) {
    final x = at(a), y = at(b);
    return x != y ? x.compareTo(y) : b.id.compareTo(a.id);
  });
}

final placeLists = Provider<PlaceLists>((ref) => PlaceLists(ref));

/// Changes to lists.
class PlaceLists {
  PlaceLists(this._ref);
  final Ref _ref;
  Db get _db => _ref.read(dbProvider);

  Future<String> make(String name, {String icon = 'heart', String? colour, ListRule? rule, String ask = ''}) async {
    final all = await _db.all(Table.lists);
    final last = all.fold(0.0, (m, r) => ((r['at'] as num?)?.toDouble() ?? 0) > m ? (r['at']! as num).toDouble() : m);
    return _db.put(Table.lists, {
      'name': name.trim().isEmpty ? w('New list') : name.trim(),
      'icon': icon,
      // The next colour, so two lists are told apart from the start.
      'colour': colour ?? YfSwatch.values[all.length % YfSwatch.values.length].name,
      'at': last + 1,
      if (rule != null) 'rule': rule.toJson(),
      if (ask.isNotEmpty) 'ask': ask,
    });
  }

  Future<void> set(String id, Map<String, Object?> fields) async {
    final r = await _db.one(Table.lists, id);
    if (r == null || r.gone) return;
    await _db.put(Table.lists, {...r.body, ...fields}..removeWhere((_, v) => v == null || v == ''), id: id);
  }

  /// The places stay. They only leave this list, and come back to it when it is brought back.
  Future<void> remove(String id) => _db.remove(Table.lists, id);

  /// Puts a place on a list, or takes it off. A place on a list is a saved place.
  Future<void> put(Spot spot, String list, {required bool on}) async {
    final y = _ref.read(yourPlacesProvider).where((x) => x.spot.same(spot)).firstOrNull;
    final now = {...?y?.lists};
    on ? now.add(list) : now.remove(list);
    await _ref.read(yourPlaces).set(spot, {'lists': now.toList(), if (on) 'saved': true});
  }

  Future<void> order(List<PlaceList> l) async {
    for (final (i, x) in l.indexed) {
      if (x.at != i + 1) await set(x.id, {'at': i + 1});
    }
  }
}
