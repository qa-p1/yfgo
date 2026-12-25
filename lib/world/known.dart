import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/looks/kind_colours.dart';
import '../map/style.dart' show hex, latinReader;
import '../map/yf_map.dart';
import 'regions.dart';

/// How known a place has to be before the map puts it over the others, by zoom. From 15 on the map has room for all.
double knownFrom(double zoom) => switch (zoom) {
  < 11.5 => 0.62,
  < 13 => 0.5,
  < 14.2 => 0.42,
  _ => 0.36,
};

/// The name for the reader. One in letters that they do not read is left to the sign of the map, which writes it in Latin ones.
String? _shown(YfPlace p) {
  final own = p.names.where((n) => n.$1 == Words.language).firstOrNull?.$2 ?? p.name;
  if (own.isEmpty || latinReader(Words.language) && !own.contains(RegExp('[A-Za-z0-9]'))) return null;
  return own;
}

/// Lifts the places that many people read about over the hundredth shop, two steps of the zoom before the others come.
final knownProvider = Provider<void>((ref) {
  final map = ref.watch(mapProvider);
  if (YfMap.plain) return;
  Timer? rest;
  var last = '';
  Future<void> look() async {
    final c = map.cam.value;
    if (c == null) return;
    if (c.zoom < 10.5 || c.zoom > 16.8) {
      if (last.isNotEmpty) map.wipe(['known']);
      last = '';
      return;
    }
    final (w, s, e, n) = map.seen;
    final hide = ref.read(settingsProvider.notifier).get(hideSetting);
    final index = (await ref.read(engineProvider.future)).index;
    if (index == null || !ref.mounted) return;
    final l = await index.knownIn(
      bounds: YfBounds(west: w, south: s, east: e, north: n),
      least: knownFrom(c.zoom),
      most: 60,
    );
    final spots = [
      for (final p in l)
        if (_shown(p) != null && !hide.contains(p.group)) (Spot.of(p), p.known),
    ];
    final key = '${Words.language}${[for (final (p, _) in spots) p.id].join(',')}';
    if (!ref.mounted || key == last) return;
    last = key;
    map
      ..knowAlso({for (final (p, _) in spots) 'n${p.id}': p}, 'known')
      ..put(
        'known',
        collection([
          for (final (p, k) in spots)
            pointAt(p.at, {
              'id': 'n${p.id}',
              'n': _shown(p.about!)!,
              'kind': p.kind,
              'k': -k,
              'day': hex(kindText(Kinds.of(p.kind).colour, dark: false)),
              'night': hex(kindText(Kinds.of(p.kind).colour, dark: true)),
            }),
        ]),
      );
  }

  void moved() {
    rest?.cancel();
    rest = Timer(const Duration(milliseconds: 300), () => look().catchError((Object e) => Log.warn('known', e)));
  }

  map.cam.addListener(moved);
  ref
    ..listen(engineProvider, (_, _) => moved())
    ..listen(setting(hideSetting), (_, _) => moved())
    ..onDispose(() {
      rest?.cancel();
      map.cam.removeListener(moved);
    });
  moved();
});
