import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/sky.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/location.dart';
import '../core/fixes.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../map/kinds.dart';
import '../world/address.dart';
import '../world/area_online.dart';
import '../world/buildings.dart';
import '../world/regions.dart';

/// What is found out about a place after it was opened.
class PlaceInfo {
  const PlaceInfo({
    required this.spot,
    required this.address,
    this.outline = const [],
    this.tall,
    this.lines = const [],
    this.door,
    this.street,
    this.gone = false,
  });

  /// The place with all its facts.
  final Spot spot;
  final YfAddress address;

  /// The building it is in.
  final List<Point> outline;

  /// Metres of that building, when the map says them.
  final double? tall;

  /// Of a street.
  final List<List<Point>> lines;

  /// The gate or entrance with the shortest way for the person.
  final Spot? door;

  /// The street it is on.
  final YfOn? street;

  /// The person said that it does not exist any more.
  final bool gone;

  /// The same with what the map says.
  PlaceInfo on(Ground? g) => g == null
      ? this
      : PlaceInfo(
          spot: spot,
          address: g.address ?? address,
          outline: g.outline,
          tall: g.tall,
          lines: lines,
          door: door,
          street: street,
          gone: gone,
        );
}

/// What the map itself says of a place: its address, and the house that it is in.
class Ground {
  const Ground({this.address, this.outline = const [], this.tall});
  final YfAddress? address;
  final List<Point> outline;
  final double? tall;
}

/// It comes alone, because far away a piece of the map has to be loaded for it, and nobody waits for that to see the hours.
final groundProvider = FutureProvider.autoDispose.family<Ground, Spot>((ref, spot) async {
  final areas = ref.read(areaOnlineProvider);
  await ref.watch(engineProvider.future);
  final address = await addressAt(areas, spot.at);
  if (spot.name.isEmpty || spot.kind == 'street' || Kinds.of(spot.kind).group == 'area') return Ground(address: address);
  try {
    final piece = await pieceAt(spot.at);
    final house = piece == null
        ? null
        : await yfBuildingAt(piece: piece, lon: spot.at.$1, lat: spot.at.$2, within: 12);
    return Ground(
      address: address,
      outline: house?.ring ?? const [],
      tall: house == null || house.height == 3.2 ? null : house.height,
    );
  } on Object catch (e) {
    Log.warn('place', e);
    return Ground(address: address);
  }
});

const _nowhere = YfAddress(door: '', house: '', street: '', area: '', city: '', country: '', line: '');

/// All facts of a place: from the index by its number, or by its name right there.
final placeProvider = FutureProvider.autoDispose.family<PlaceInfo, Spot>((ref, spot) async {
  final online = ref.read(areaOnlineProvider), engine = ref.watch(engineProvider.future);
  // In a large city far away these are the best known places. What is not among them comes later, and makes this anew.
  final index = await online.best(spot.at), e = await engine;
  if (index == null) return PlaceInfo(spot: spot, address: _nowhere);
  final (lon, lat) = spot.at;
  YfPlace? about = spot.about;
  if (about == null && spot.id != null && spot.id != 0) about = await index.place(id: spot.id!, lon: lon, lat: lat);
  if (about == null && spot.name.isNotEmpty) {
    final l = await index.near(
      lon: lon,
      lat: lat,
      only: const YfFilter(flags: [], open: false, kinds: []),
      within: 140,
      most: 60,
      when: 0,
    );
    final names = {spot.name.toLowerCase(), ...spot.names.values.map((n) => n.toLowerCase())};
    about = l
        .map((n) => n.place)
        .where((p) => names.contains(p.name.toLowerCase()) || p.names.any((n) => names.contains(n.$2.toLowerCase())))
        .firstOrNull;
  }
  final named = spot.name.isNotEmpty || (spot.id ?? 0) != 0;
  if (about == null && named && !e.covers(spot.at)) online.index(spot.at).ignore();
  final said = saidOf(ref.watch(fixesProvider), about == null ? spot : Spot.of(about));
  final known = about == null
      ? spot
      : Spot(
          at: (about.lon, about.lat),
          name: spot.name.isNotEmpty ? spot.name : about.name,
          kind: about.kind == 'place' && spot.kind != 'place' ? spot.kind : about.kind,
          id: about.id,
          names: {...spot.names, for (final (l, n) in about.names) l: n},
          about: about,
          street: yfDoor(house: about.house, street: about.street, lon: about.lon, lat: about.lat),
          area: about.area.isNotEmpty ? about.area : spot.area,
          note: spot.note,
          source: about.source,
        );
  // What the person corrected is right on their map at once.
  final full = said == null ? known : fixedSpot(known, said.tags);
  final address = await index.at(lon: full.at.$1, lat: full.at.$2);
  final group = Kinds.of(full.kind).group;
  if (full.kind == 'street') {
    final lines = full.id == null
        ? const <List<Point>>[]
        : await index.streetLines(id: full.id!, lon: full.at.$1, lat: full.at.$2);
    return PlaceInfo(spot: full, address: address, lines: lines);
  }
  if (group == 'area') return PlaceInfo(spot: full, address: address);

  YfOn? street;
  try {
    final m = await e.roads?.matched(
      track: [YfFix(lon: full.at.$1, lat: full.at.$2, when: 0, off: 25, speed: -1, heading: -1)],
      by: YfBy.walk,
    );
    street = m?.on_.whereType<YfOn>().firstOrNull;
  } on Object catch (e) {
    Log.warn('place', e);
  }
  final door = await _door(ref, e, full, group);
  return PlaceInfo(
    spot: full,
    address: address,
    door: door,
    street: street,
    gone: said?.gone ?? false,
  );
});

/// The gate, entrance or metro exit with the shortest whole trip from where the person is.
Future<Spot?> _door(Ref ref, Engine e, Spot s, String group) async {
  const wide = {'park': 700.0, 'sight': 350.0, 'move': 260.0, 'nature': 900.0, 'fun': 300.0, 'body': 300.0};
  final me = ref.read(meProvider).at, within = wide[group], roads = e.roads, index = e.index;
  if (within == null || me == null || roads == null || index == null || metresBetween(me, s.at) > 60000) return null;
  final station = const {'metro', 'train', 'tram'}.contains(s.kind);
  final l = await index.near(
    lon: s.at.$1,
    lat: s.at.$2,
    only: YfFilter(flags: const [], open: false, kinds: [if (station) 'metro_gate' else 'gate']),
    within: within,
    most: 12,
    when: 0,
  );
  // A gate counts when it says that it is one of this place, by its name, or lies close to it.
  final word = s.name.toLowerCase().split(' ').first;
  final gates = [
    for (final n in l)
      if (n.metres < 90 || station || n.place.name.toLowerCase().contains(word)) n.place,
  ];
  if (gates.isEmpty) return null;
  try {
    final by = metresBetween(me, s.at) < 2500 ? YfBy.walk : YfBy.car;
    final t = await roads.table(stops: [me, for (final g in gates) (g.lon, g.lat)], by: by, stop: YfStop());
    var best = -1;
    for (var i = 0; i < gates.length; i++) {
      if (t[i + 1] < 80000 && (best < 0 || t[i + 1] < t[best + 1])) best = i;
    }
    if (best < 0) return null;
    final g = Spot.of(gates[best]);
    return g.name.isNotEmpty
        ? g
        : Spot(at: g.at, kind: g.kind, id: g.id, about: g.about, source: g.source, name: Kinds.of(g.kind).title);
  } on Object catch (e) {
    Log.warn('place', e);
    return null;
  }
}

/// How long it takes to go there, over the real streets.
class WayThere {
  const WayThere({this.walk, this.car});

  /// Seconds, null when no way is known.
  final double? walk, car;

  /// On foot when it is a short walk, else by car.
  YfBy get by => walk != null && (walk! < 16 * 60 || car == null) ? YfBy.walk : YfBy.car;
  double get best => (by == YfBy.walk ? walk : car) ?? walk ?? car!;
}

final wayThereProvider = FutureProvider.autoDispose.family<WayThere?, Spot>((ref, s) async {
  // Again only when the person has moved about 100 m.
  final near = ref.watch(
    meProvider.select((m) => m.at == null ? null : ((m.at!.$1 * 1000).round(), (m.at!.$2 * 1000).round())),
  );
  final me = ref.read(meProvider).at, roads = (await ref.watch(engineProvider.future)).roads;
  if (near == null || me == null || roads == null) return null;
  final far = metresBetween(me, s.at);
  if (far > 400000 || far < 15) return null;
  Future<double?> of(YfBy by) async {
    try {
      final t = (await roads.table(stops: [me, s.at], by: by, stop: YfStop()))[1];
      return t > 0 && t < 80000 ? t : null;
    } on Object {
      return null;
    }
  }

  final walk = far < 12000 ? await of(YfBy.walk) : null, car = await of(YfBy.car);
  return walk == null && car == null ? null : WayThere(walk: walk, car: car);
});

/// The moment of arrival when the person leaves now.
int arrival(WayThere? t) => Clock.unix + (t?.best ?? 0).round();
