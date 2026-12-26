import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/sky.dart';
import '../core/bridge/api/stop.dart';
import '../core/bridge/api/view.dart';
import '../core/clock.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import 'area_online.dart';
import 'buildings.dart';
import 'heights.dart';
import 'tile_at.dart';

/// Something in the direction you look.
class Looked {
  const Looked(this.spot, this.metres, {this.beside = 0, this.high = 0, this.house = false});
  final Spot spot;
  final double metres;

  /// Degrees beside the middle of your look, left is less than 0.
  final double beside;

  /// Metres that a house is high, or a hill over the sea.
  final double high;

  /// It is the house that you look at first.
  final bool house;
}

/// Degrees from [a] to [b] the shorter way, -180 to 180.
double turned(double a, double b) => (b - a + 540) % 360 - 180;

/// Things that are seen from far, when many people know them.
const _tall = [
  'peak', 'monument', 'fort', 'sight', 'temple', 'mosque', 'church', 'worship', 'gurdwara', 'stadium', 'waterfall', //
  'island', 'mall', 'university', 'airport',
];

/// How wide a thing counts to both sides of the look: a small one near you fills more of it than a large one far away.
double _wide(double metres, double size) => (math.atan2(size, metres) * 180 / math.pi).clamp(3.0, 28.0);

/// What lies in one direction from here, the first thing that you see first: a house or what is in it, named places, known
/// things far away, hills that nothing hides, and the next street.
Future<List<Looked>> lookAlong(WidgetRef ref, Point at, double heading) async {
  final areas = ref.read(areaOnlineProvider), index = await areas.best(at);
  // The small things are there for the next look.
  areas.index(at).ignore();
  final out = <Looked>[], had = <int>{};
  void add(Looked l) {
    if (had.add(l.spot.id ?? l.spot.name.hashCode) && !out.any((o) => o.spot.same(l.spot))) out.add(l);
  }

  Future<List<YfNear>> near(Point p, double within, int most, [List<String> kinds = const []]) async =>
      await index?.near(
        lon: p.$1,
        lat: p.$2,
        only: YfFilter(flags: const [], open: false, kinds: kinds),
        within: within,
        most: most,
        when: Clock.unix,
      ) ??
      const [];

  // The first house on the line, and what is in it.
  final house = await _house(at, heading);
  if (house != null) {
    final (b, far) = house;
    final m = _middle(b.ring), size = b.ring.map((p) => metresBetween(m, p)).fold(8.0, math.max);
    final inside = [
      for (final n in await near(m, size + 6, 12))
        if (n.place.name.isNotEmpty) n,
    ]..sort((a, b) => b.place.known.compareTo(a.place.known));
    if (inside.isEmpty) {
      add(Looked(Spot(at: m), far, high: b.height, house: true));
    }
    for (final n in inside.take(3)) {
      add(Looked(Spot.of(n.place), far, high: b.height, house: true));
    }
  }

  // Named things near, then known ones far away.
  final l = <(double, Looked)>[];
  void look(YfNear n, double size, double most) {
    final p = (n.place.lon, n.place.lat), off = turned(heading, bearingTo(at, p)), wide = _wide(n.metres, size);
    if (n.place.name.isEmpty || n.metres < 4 || off.abs() > wide) return;
    l.add((
      (1 - off.abs() / wide) + n.place.known + (1 - n.metres / most),
      Looked(Spot.of(n.place), n.metres, beside: off),
    ));
  }

  for (final n in await near(at, 260, 200)) {
    look(n, 14, 260);
  }
  for (final n in await near(at, 25000, 400, _tall)) {
    if (n.metres > 260 && n.place.known > 0.3) look(n, 90, 25000);
  }
  l.sort((a, b) => b.$1.compareTo(a.$1));
  for (final (_, x) in l.take(6)) {
    add(x);
  }
  for (final h in await _hills(ref, at, heading, await near(at, 60000, 300, const ['peak']))) {
    add(h);
  }
  final street = await _street(index, at, heading);
  if (street != null) add(street);
  return out;
}

/// The first other street on the line.
Future<Looked?> _street(YfIndex? index, Point at, double heading) async {
  if (index == null) return null;
  final own = (await index.at(lon: at.$1, lat: at.$2)).street;
  for (var m = 25.0; m <= 400; m += 25) {
    final p = goFrom(at, heading, m), a = await index.at(lon: p.$1, lat: p.$2);
    if (a.street.isNotEmpty && a.street != own) return Looked(Spot(at: p, name: a.street, kind: 'street'), m);
  }
  return own.isEmpty ? null : Looked(Spot(at: at, name: own, kind: 'street'), 0);
}

Future<(YfBuilding, double)?> _house(Point at, double heading) async {
  final had = <(int, int), YfPieceAt?>{};
  for (var m = 6.0; m <= 420; m += m < 120 ? 7 : 14) {
    final p = goFrom(at, heading, m), t = tileOf(p, buildingsZoom);
    if (!had.containsKey(t)) had[t] = (await bringPieces([t], buildingsZoom)).firstOrNull;
    final piece = had[t];
    if (piece == null) continue;
    final b = await yfBuildingAt(piece: piece, lon: p.$1, lat: p.$2, within: 1);
    if (b != null) return (b, m);
  }
  return null;
}

Point _middle(List<Point> ring) => (
  ring.fold(0.0, (a, p) => a + p.$1) / ring.length, //
  ring.fold(0.0, (a, p) => a + p.$2) / ring.length,
);

/// Hills that the land between does not hide.
Future<List<Looked>> _hills(WidgetRef ref, Point at, double heading, List<YfNear> peaks) async {
  final there = [
    for (final p in peaks)
      if (turned(heading, bearingTo(at, (p.place.lon, p.place.lat))).abs() < 12) p,
  ];
  if (there.isEmpty) return const [];
  try {
    final h = await ref.sure(heightsProvider.future), client = ref.read(clientProvider);
    final far = there.map((p) => p.metres).reduce(math.max);
    for (final p in await h.missing(line: [at, goFrom(at, heading, math.min(far, 60000))])) {
      final b = await loadHeight(client, p.z, p.x, p.y);
      if (b != null) await h.give(z: p.z, x: p.x, y: p.y, picture: b);
    }
    final line = await h.skyline(lon: at.$1, lat: at.$2, eye: 1.7, far: far + 500, stop: YfStop());
    if (line == null) throw StateError('no heights here');
    final l = await h.peaks(
      skyline: line,
      peaks: [
        for (final p in there)
          YfPeak(
            id: p.place.id,
            name: Spot.of(p.place).title,
            lon: p.place.lon,
            lat: p.place.lat,
            height: _ele(p.place),
            known: p.place.known,
          ),
      ],
      far: far + 500,
      apart: 2,
    );
    return [
      for (final s in l.take(4))
        Looked(
          Spot.of(there.firstWhere((p) => p.place.id == s.peak.id).place),
          s.metres,
          beside: turned(heading, s.angles.azimuth),
          high: s.peak.height,
        ),
    ];
  } on Object catch (e) {
    Log.warn('look', e);
    // Without heights: by direction alone.
    return [
      for (final p in there.take(3))
        Looked(
          Spot.of(p.place),
          p.metres,
          beside: turned(heading, bearingTo(at, (p.place.lon, p.place.lat))),
          high: _ele(p.place),
        ),
    ];
  }
}

double _ele(YfPlace p) =>
    double.tryParse(p.more.where((m) => m.$1 == 'ele').firstOrNull?.$2.replaceAll(RegExp('[^0-9.]'), '') ?? '') ?? 0;
