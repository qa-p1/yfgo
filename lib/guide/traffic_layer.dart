import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/keys.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../map/layers/layer.dart';
import 'traffic.dart';

/// Colours on the roads: green is free, red is a jam. It is in the list of layers as soon as there is a key of TomTom.
void watchTraffic(WidgetRef ref) {
  void match(String key) {
    MapLayers.add([
      if (key.isNotEmpty)
        MapLayer(
          id: 'traffic',
          title: 'Traffic now',
          detail: 'Green is free, red is a jam',
          icon: Ph.trafficCone,
          words: 'jam road speed tomtom live',
          order: 12,
          online: true,
          credit: 'TomTom',
          sources: {'traffic': pictures('traffic')},
          layers: (_) => [
            {
              'id': 'traffic',
              'type': 'raster',
              'source': 'traffic',
              'below': 'water-names',
              'paint': {'raster-opacity': 0.8},
            },
          ],
          start: (ref, _) => giveFrom(
            ref.read(clientProvider),
            'traffic',
            // Read again for each piece: the person may change the key.
            (z, x, y) => Traffic.tile(ref.read(settingsProvider.notifier).get(tomtomKey), z, x, y),
            keep: const Duration(minutes: 3),
          ),
        ),
    ]);
    if (key.isEmpty)
      MapLayers.all.value = [
        for (final l in MapLayers.all.value)
          if (l.id != 'traffic') l,
      ];
  }

  ref.listenManual(setting(tomtomKey), (_, key) => match(key), fireImmediately: true);
}
