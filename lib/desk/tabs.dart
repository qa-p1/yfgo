import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/layers/layer.dart';
import '../map/yf_map.dart';

/// One of several maps: where it looks, its colours, its layers, and the page that lies over it.
@immutable
class MapTab {
  const MapTab({this.name = '', required this.cam, required this.look, this.layers = const [], this.page});
  final String name, look;
  final Cam cam;
  final List<String> layers;

  /// What the router gives back to open the same pages again. It lives as long as the app.
  final Object? page;

  static MapTab? read(Object? j) {
    if (j is! Map || j['at'] is! List || (j['at'] as List).length != 5) return null;
    final l = [for (final x in j['at'] as List) x is num ? x.toDouble() : 0.0];
    return MapTab(
      name: '${j['name'] ?? ''}',
      look: '${j['look'] ?? 'Calm'}',
      layers: (j['layers'] as List?)?.whereType<String>().toList() ?? const [],
      cam: Cam((l[0], l[1]), l[2], bearing: l[3], pitch: l[4]),
    );
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'look': look,
    'layers': layers,
    'at': [cam.at.$1, cam.at.$2, cam.zoom, cam.bearing, cam.pitch],
  };
}

@immutable
class MapTabs {
  const MapTabs(this.all, this.now);
  final List<MapTab> all;
  final int now;
}

const _kept = Setting<List<Object?>>('desk.tabs', []);
const _open = Setting('desk.tab', 0);

/// Several maps at once, as a browser has pages. There is one map engine: the tabs take turns with it.
final tabsProvider = NotifierProvider<Tabs, MapTabs>(Tabs.new);

class Tabs extends Notifier<MapTabs> {
  static const most = 12;

  /// The pages that are open now, and a way to open them again. The shell gives both.
  Object? Function()? pages;
  void Function(Object? page)? show;

  Settings get _set => ref.read(settingsProvider.notifier);
  MapHands get _hands => ref.read(mapProvider);

  @override
  MapTabs build() {
    final s = ref.read(settingsProvider.notifier), l = [for (final j in s.get(_kept)) ?MapTab.read(j)];
    return l.length < 2 ? const MapTabs([], 0) : MapTabs(l, s.get(_open).clamp(0, l.length - 1));
  }

  MapTab _here(String name) => MapTab(
    name: name,
    cam: _hands.cam.value ?? Cam(_hands.middle, 14),
    look: _set.get(lookSetting),
    layers: _set.get(layersOn),
    page: pages?.call(),
  );

  void _put(List<MapTab> l, int now) {
    state = l.length < 2 ? const MapTabs([], 0) : MapTabs(l, now);
    _set
      ..put(_kept, [for (final t in state.all) t.toJson()])
      ..put(_open, state.now);
  }

  /// All tabs, with the one that is seen as it is at this moment.
  List<MapTab> get _all => state.all.isEmpty
      ? [
          _here(w('Map {n}', {'n': 1})),
        ]
      : ([...state.all]..[state.now] = _here(state.all[state.now].name));

  /// Another map that begins where this one is.
  void add() {
    final l = _all;
    if (l.length >= most) return;
    var n = l.length + 1;
    while (l.any((t) => t.name == w('Map {n}', {'n': n}))) {
      n++;
    }
    final at = (state.all.isEmpty ? 0 : state.now) + 1;
    _put([...l]..insert(at, _here(w('Map {n}', {'n': n}))), at);
    show?.call(null);
  }

  void open(int i) {
    if (i < 0 || i >= state.all.length || i == state.now) return;
    final l = _all;
    _put(l, i);
    _go(l[i]);
  }

  void step(int by) => state.all.isEmpty ? null : open((state.now + by) % state.all.length);

  void close(int i) {
    if (i < 0 || i >= state.all.length) return;
    final l = _all, was = state.now;
    l.removeAt(i);
    final now = was == i ? (i >= l.length ? l.length - 1 : i) : (was > i ? was - 1 : was);
    _put(l, now);
    if (was == i) _go(l[now]);
  }

  void name(int i, String name) {
    if (i < 0 || i >= state.all.length || name.trim().isEmpty) return;
    final l = _all, t = l[i];
    l[i] = MapTab(name: name.trim(), cam: t.cam, look: t.look, layers: t.layers, page: t.page);
    _put(l, state.now);
  }

  void _go(MapTab t) {
    _set
      ..put(lookSetting, t.look)
      ..put(layersOn, t.layers);
    show?.call(t.page);
    _hands
      ..follow.value = Follow.off
      ..fly(t.cam.at, zoom: t.cam.zoom, bearing: t.cam.bearing, pitch: t.cam.pitch, quick: true);
  }
}
