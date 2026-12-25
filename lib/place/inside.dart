import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/kinds.dart';

/// What a thing inside a building is.
enum RoomKind { room, hall, corridor, stairs, lift, toilet, door }

/// A room, a corridor or a shop on one or more floors.
class Room {
  const Room(this.kind, this.floors, this.at, {this.ring = const [], this.name = '', this.of = '', this.hours = ''});
  final RoomKind kind;
  final List<double> floors;
  final Point at;

  /// Its walls. Empty for a point.
  final List<Point> ring;
  final String name;

  /// The kind of place, as in `Kinds`. Empty for a room that is none.
  final String of;
  final String hours;
  Spot get spot => Spot(at: at, name: name, kind: of);
}

/// A building from inside.
class Inside {
  const Inside(this.rooms, this.floors);
  final List<Room> rooms;

  /// From the lowest to the highest.
  final List<double> floors;
  bool get empty => rooms.isEmpty;

  /// The floor one comes in on, as good as the map knows.
  double get first => floors.contains(0) ? 0 : floors.reduce((a, b) => a.abs() <= b.abs() ? a : b);
  List<Room> on(double floor) => [
    for (final r in rooms)
      if (r.floors.contains(floor)) r,
  ];
}

/// Reads `level` of OpenStreetMap: "0", "1;2", "-1-2", "0.5". Nonsense gives nothing.
List<double> floorsOf(String level) {
  final out = <double>{};
  for (final part in level.split(RegExp('[;,]'))) {
    final t = part.trim(), one = double.tryParse(t);
    if (one != null) {
      if (one.isFinite && one.abs() < 200) out.add(one);
      continue;
    }
    final m = RegExp(r'^(-?\d+(?:\.\d+)?)\s*-\s*(-?\d+(?:\.\d+)?)$').firstMatch(t);
    if (m == null) continue;
    final a = double.parse(m[1]!), b = double.parse(m[2]!);
    if (b < a || b - a > 60 || a.abs() > 200) continue;
    for (var f = a; f <= b; f++) {
      out.add(f);
    }
  }
  return out.toList()..sort();
}

/// Reads the answer of Overpass (`out tags geom`).
Inside insideOf(Object? json, {required String Function(String osm) kindOf, String language = ''}) {
  final rooms = <Room>[], count = <double, int>{};
  for (final e in ((json as Map?)?['elements'] as List?) ?? const []) {
    if (e is! Map || e['tags'] is! Map) continue;
    final t = e['tags'] as Map;
    String tag(String k) => '${t[k] ?? ''}';
    final floors = floorsOf(tag('level').isEmpty ? tag('repeat_on') : tag('level'));
    if (floors.isEmpty) continue;
    var ring = const <Point>[];
    Point at;
    if (e['geometry'] case final List g) {
      final l = [
        for (final p in g)
          if (p is Map && p['lon'] is num && p['lat'] is num)
            ((p['lon'] as num).toDouble(), (p['lat'] as num).toDouble()),
      ];
      if (l.length < 3) continue;
      if (l.length > 3 && l.first == l.last) ring = l;
      at = middleOf(l);
    } else if (e['lon'] is num && e['lat'] is num) {
      at = ((e['lon'] as num).toDouble(), (e['lat'] as num).toDouble());
    } else {
      continue;
    }
    var of = '';
    for (final k in const ['amenity', 'shop', 'tourism', 'leisure', 'office', 'healthcare']) {
      if (tag(k).isEmpty) continue;
      of = kindOf(tag(k));
      if (of.isEmpty && k == 'shop') of = kindOf('shop');
      if (of.isNotEmpty) break;
    }
    final kind = tag('highway') == 'elevator' || tag('room') == 'elevator' || tag('indoor') == 'elevator'
        ? RoomKind.lift
        : tag('highway') == 'steps' || tag('room') == 'stairs' || tag('stairs') == 'yes' || tag('conveying').isNotEmpty
        ? RoomKind.stairs
        : tag('amenity') == 'toilets' || tag('room') == 'toilets' || tag('room') == 'toilet'
        ? RoomKind.toilet
        : tag('indoor') == 'corridor'
        ? RoomKind.corridor
        : tag('indoor') == 'area'
        ? RoomKind.hall
        : tag('indoor') == 'door' || tag('door').isNotEmpty
        ? RoomKind.door
        : RoomKind.room;
    if (kind == RoomKind.door) continue;
    // A platform of rails on the street and a bench are not what one looks for here.
    if (ring.isEmpty && kind == RoomKind.room && of.isEmpty) continue;
    rooms.add(
      Room(
        kind,
        floors,
        at,
        ring: ring,
        name: [
          if (kind == RoomKind.lift || kind == RoomKind.stairs)
            tag('ref').isEmpty ? '' : '${kind == RoomKind.lift ? w('Lift') : w('Stairs')} ${tag('ref')}'
          else ...[
            tag('name:$language'),
            tag('name'),
            tag('brand'),
            tag('ref'),
          ],
        ].firstWhere((x) => x.isNotEmpty, orElse: () => ''),
        of: of,
        hours: tag('opening_hours'),
      ),
    );
    // Stairs and lifts reach floors on which nobody has drawn anything.
    if (kind != RoomKind.lift && kind != RoomKind.stairs) {
      for (final f in floors) {
        count[f] = (count[f] ?? 0) + 1;
      }
    }
  }
  final floors = count.keys.toList()..sort();
  return floors.isEmpty ? const Inside([], []) : Inside(rooms, floors);
}

/// The middle of a shape by its corners.
Point middleOf(List<Point> l) {
  final n = l.length > 1 && l.first == l.last ? l.length - 1 : l.length;
  var x = 0.0, y = 0.0;
  for (var i = 0; i < n; i++) {
    x += l[i].$1;
    y += l[i].$2;
  }
  return (x / n, y / n);
}

/// The kinds of buildings that people get lost in.
const lostInside = {'mall', 'train', 'metro', 'airport', 'museum', 'hospital', 'university', 'market'};

/// Open servers that answer questions about OpenStreetMap. The second is asked when the first is busy.
const _asked = ['overpass.private.coffee/api', 'overpass-api.de/api', 'maps.mail.ru/osm/tools/overpass/api'];

/// What OpenStreetMap knows of the inside of a building, kept for 30 days. The place is rounded to about 100 m.
final insideProvider = FutureProvider.autoDispose.family<Inside, Spot>((ref, s) async {
  final client = ref.read(clientProvider);
  double r(double x) => (x * 1000).round() / 1000;
  final (lon, lat) = (r(s.at.$1), r(s.at.$2));
  final high = s.kind == 'airport' ? 0.006 : 0.0027;
  final wide = high / math.max(0.2, math.cos(lat * math.pi / 180));
  final box = [lat - high, lon - wide, lat + high, lon + wide].map((x) => x.toStringAsFixed(4)).join(',');
  final ask =
      '[out:json][timeout:20][bbox:$box];'
      '(way[indoor~"^(room|area|corridor)\$"][level];node[shop][level];node[amenity][level];'
      'nwr[highway=elevator];way[highway=steps][level];);out tags geom 2500;';
  AppFailure? last;
  for (final host in _asked) {
    try {
      final a = await client.get(
        Uri.parse('https://$host/interpreter').replace(queryParameters: {'data': ask}),
        why: Why.layer,
        keep: const Duration(days: 30),
        limit: const Duration(seconds: 25),
      );
      if (a.status != 200) {
        Log.say('inside', 'status ${a.status}');
        continue;
      }
      final kinds = {
        for (final k in Kinds.all) ...{k.id: k.id, for (final o in k.osm) o: k.id},
      };
      final bytes = a.bytes, language = Words.language;
      final link = ref.mounted ? ref.keepAlive() : null;
      final i = await _read(bytes, kinds, language);
      link?.close();
      return i;
    } on Object catch (e) {
      last = AppFailure.of(e);
      if (client.offline()) break;
    }
  }
  throw last ?? AppFailure('inside', w('The plan of this building cannot be loaded now.'));
}, retry: (_, _) => null);

Future<Inside> _read(List<int> bytes, Map<String, String> kinds, String language) =>
    Isolate.run(() => insideOf(jsonDecode(utf8.decode(bytes)), kindOf: (x) => kinds[x] ?? '', language: language));

/// "Ground floor", "Floor 2", "Basement 1". Half floors keep their number.
String floorName(double f) => f == 0
    ? w('Ground floor')
    : f < 0
    ? w('Basement {n}', {'n': _short(-f)})
    : w('Floor {n}', {'n': _short(f)});
String floorShort(double f) => f == 0 ? w('G') : _short(f);
String _short(double f) => f == f.roundToDouble() ? '${f.round()}' : f.toStringAsFixed(1);

/// The rooms of a floor as shapes for the map.
Map<String, Object?> roomShapes(Inside i, double floor, String Function(Room) colour) => collection([
  for (final r in i.on(floor)) ...[
    if (r.ring.isNotEmpty) shapeOf([r.ring], {'c': colour(r), 'k': r.kind.name}),
    if (r.name.isNotEmpty || r.kind == RoomKind.lift || r.kind == RoomKind.stairs || r.kind == RoomKind.toilet)
      pointAt(r.at, {
        't': r.name.isNotEmpty
            ? r.name
            : switch (r.kind) {
                RoomKind.lift => w('Lift'),
                RoomKind.stairs => w('Stairs'),
                _ => w('Toilet'),
              },
        's': r.of.isNotEmpty || r.kind == RoomKind.room ? 0 : 1,
      }),
  ],
]);
