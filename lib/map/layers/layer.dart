import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/log.dart';
import '../../core/net/client.dart';
import '../../core/settings.dart';
import '../hands.dart';
import '../tiles.dart';
import '../yf_map.dart';

/// Layers that the person switched on. They stay on.
const layersOn = Setting<List<String>>('map.layers', []);

/// One thing that can lie over the map. A new one is one file: make it and give it to [MapLayers.add].
class MapLayer {
  const MapLayer({
    required this.id,
    required this.title,
    required this.icon,
    this.detail = '',
    this.words = '',
    this.order = 50,
    this.online = false,
    this.credit = '',
    this.setting,
    this.sources = const {},
    this.layers,
    this.start,
    this.control,
  });
  final String id;

  /// English, shown through `w()`.
  final String title, detail;
  final IconData icon;

  /// Other words that find it.
  final String words;
  final int order;

  /// It shows nothing without the internet.
  final bool online;

  /// Who made it. Stands beside "© OpenStreetMap" while the layer is seen.
  final String credit;

  /// The style draws it by itself when this is on: then it has no [sources] and no [layers].
  final Setting<bool>? setting;
  final Map<String, Map<String, Object?>> sources;

  /// Layers of the style, by the colours of now. One with `"below": "<id>"` goes under that one.
  final List<Map<String, Object?>> Function(bool dark)? layers;

  /// Runs while the layer is on. What it gives back ends it.
  final VoidCallback Function(Ref ref, MapHands hands)? start;

  /// Something to set, under its row while it is on: the hour, the year.
  final Widget Function(BuildContext context)? control;
}

/// All layers of the app.
abstract final class MapLayers {
  static final ValueNotifier<List<MapLayer>> all = ValueNotifier(const []);
  static void add(Iterable<MapLayer> l) =>
      all.value = [...all.value.where((a) => !l.any((b) => b.id == a.id)), ...l]
        ..sort((a, b) => a.order.compareTo(b.order));
}

final layersProvider = NotifierProvider<LayersLive, Set<String>>(LayersLive.new);

/// Puts layers on the map and takes them off again without a trace.
class LayersLive extends Notifier<Set<String>> {
  final Map<String, VoidCallback> _ends = {};
  MapHands get _hands => ref.read(mapProvider);

  @override
  Set<String> build() {
    void again() => scheduleMicrotask(() => ref.mounted ? _match() : null);
    MapLayers.all.addListener(again);
    ref
      ..onDispose(() {
        MapLayers.all.removeListener(again);
        for (final f in _ends.values) {
          f();
        }
      })
      ..listen(setting(layersOn), (_, _) => again());
    again();
    return const {};
  }

  bool isOn(MapLayer l) => l.setting != null
      ? ref.read(settingsProvider.notifier).get(l.setting!)
      : ref.read(settingsProvider.notifier).get(layersOn).contains(l.id);

  void put(MapLayer l, bool on) {
    final s = ref.read(settingsProvider.notifier);
    if (l.setting != null) {
      s.put(l.setting!, on);
      state = {...state};
      return;
    }
    final now = s.get(layersOn);
    s.put(
      layersOn,
      on
          ? {...now, l.id}.toList()
          : [
              for (final x in now)
                if (x != l.id) x,
            ],
    );
  }

  void _match() {
    final want = ref.read(settingsProvider.notifier).get(layersOn).toSet(), hands = _hands;
    for (final l in MapLayers.all.value) {
      final on = want.contains(l.id), was = _ends.containsKey(l.id);
      if (on == was || l.setting != null) continue;
      if (on) {
        final end = l.start?.call(ref, hands);
        final list = l.layers?.call(false) ?? const [];
        hands.addLayers(l.sources, list);
        _ends[l.id] = () {
          hands.removeLayers(l.sources.keys, [for (final x in list) '${x['id']}']);
          end?.call();
        };
      } else {
        _ends.remove(l.id)!();
      }
    }
    state = _ends.keys.toSet();
  }
}

/// Who has to be named beside the map now.
final layerCredits = Provider<List<String>>((ref) {
  ref.watch(layersProvider);
  return [
    for (final l in MapLayers.all.value)
      if (l.credit.isNotEmpty && ref.watch(layersProvider).contains(l.id)) l.credit,
  ];
});

/// Gives the map engine pictures or pieces that come from an address, one after the other through the one client.
VoidCallback giveFrom(
  YfClient client,
  String kind,
  Uri? Function(int z, int x, int y) at, {
  Duration keep = const Duration(days: 30),
}) {
  MapTiles.give(kind, (z, x, y, cancelled) async {
    final u = at(z, x, y);
    if (u == null) return const NoPiece();
    try {
      final a = await client.get(u, why: Why.layer, keep: keep, cancelled: cancelled);
      return switch (a.status) {
        200 => Piece(a.bytes),
        204 || 400 || 403 || 404 => const NoPiece(),
        _ => const LaterPiece(),
      };
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e is! OnlyOffline && !e.stopped) Log.say('layer', '$kind ${e.code}');
      return const LaterPiece();
    }
  });
  return () => MapTiles.stop(kind);
}

/// A source of pictures for [MapLayer.sources].
Map<String, Object?> pictures(String kind, {int size = 256, int deepest = 17, int lowest = 0}) => {
  'type': 'raster',
  'tiles': ['yfgo://$kind/{z}/{x}/{y}'],
  'tileSize': size,
  'minzoom': lowest,
  'maxzoom': deepest,
};
