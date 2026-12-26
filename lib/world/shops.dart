import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/looks/kind_colours.dart';
import '../map/style.dart' show hex, latinReader;
import '../map/yf_map.dart';
import 'area_online.dart';
import 'regions.dart';

/// From this zoom on the map shows the businesses of the open lists between the places of OpenStreetMap.
const shopsFrom = 14.6;

/// Steps in which less sure entries come in, as `on_map` in the core has them.
int _step(double zoom) => zoom < shopsFrom
    ? 0
    : zoom < 15.6
    ? 1
    : zoom < 16.8
    ? 2
    : 3 + ((zoom - 16.8) / 0.7).floor();

/// Puts the shops, restaurants and doctors of the lists on the map when it rests. Where no area is saved, the places of the
/// surroundings are loaded for it, once.
final shopsProvider = Provider<void>((ref) {
  final map = ref.watch(mapProvider);
  if (YfMap.plain) return;
  YfBounds? box;
  var step = 0, busy = false, again = false;

  void clear() {
    if (step == 0) return;
    step = 0;
    box = null;
    map
      ..knowAlso(const {}, 'shops')
      ..wipe(['shops']);
  }

  Future<void> look() async {
    final Cam? c = map.resting.value ?? map.cam.value;
    if (c == null) return;
    final now = _step(c.zoom);
    if (now == 0) return clear();
    final (w, s, e, n) = map.seen;
    final was = box;
    if (e <= w) return;
    // Still inside of what is drawn, and as close as then.
    if (was != null && now == step && w >= was.west && e <= was.east && s >= was.south && n <= was.north) return;
    // The best known places are enough here: a map has room for a few hundred. They are a megabyte at the most, so mobile data will do.
    final index = await ref
        .read(areaOnlineProvider)
        .index(c.at, whole: false, reach: metresBetween((w, s), (e, n)) / 2);
    if (index == null || !ref.mounted) return;
    final dx = (e - w) * 0.25, dy = (n - s) * 0.25;
    final b = YfBounds(west: w - dx, south: s - dy, east: e + dx, north: n + dy);
    final hide = ref.read(settingsProvider.notifier).get(hideSetting);
    final l = await index.onMap(
      bounds: b,
      zoom: c.zoom,
      without: [
        for (final k in Kinds.all)
          if (hide.contains(k.group)) k.id,
      ],
      most: 320,
    );
    if (!ref.mounted) return;
    box = b;
    step = now;
    final spots = [
      for (final p in l)
        if (_shown(p) case final String name) (Spot.of(p), name),
    ];
    map
      ..knowAlso({for (final (p, _) in spots) 's${p.id}': p}, 'shops')
      ..put(
        'shops',
        collection([
          for (final (p, name) in spots)
            pointAt(p.at, {
              'id': 's${p.id}',
              'n': name,
              'kind': p.kind,
              'day': hex(kindText(Kinds.of(p.kind).colour, dark: false)),
              'night': hex(kindText(Kinds.of(p.kind).colour, dark: true)),
            }),
        ]),
      );
  }

  Future<void> run() async {
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    try {
      do {
        again = false;
        await look();
      } while (again && ref.mounted);
    } on Object catch (e) {
      Log.warn('shops', e);
    } finally {
      busy = false;
    }
  }

  void anew() {
    box = null;
    run().ignore();
  }

  map.resting.addListener(run);
  ref
    ..listen(engineProvider, (_, _) => anew())
    ..listen(setting(hideSetting), (_, _) => anew())
    ..onDispose(() => map.resting.removeListener(run));
  run().ignore();
});

/// The name for the reader. One in letters that they do not read is left out: a sign without a name helps nobody.
String? _shown(YfPlace p) {
  final own = p.names.where((n) => n.$1 == Words.language).firstOrNull?.$2 ?? p.name;
  if (own.isEmpty || latinReader(Words.language) && !own.contains(RegExp('[A-Za-z0-9]'))) return null;
  return own.length > 42 ? '${own.substring(0, 40).trimRight()}…' : own;
}
