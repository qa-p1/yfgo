import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show IconData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/tiles.dart';
import '../core/bridge/api/transit.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/layers/layer.dart';
import '../map/looks/inks.dart';
import '../map/tiles.dart';
import 'area_online.dart';
import 'heights.dart';
import 'maker.dart' show satelliteAddress;
import 'regions.dart';
import 'rides.dart';
import 'tile_at.dart';

/// Heights and satellite pictures for the map engine: from the regions, then from the internet.
final picturesProvider = Provider<void>((ref) {
  Future<YfTiles?> open(Part p) async {
    final files = [
      for (final r in ref.watch(regionsProvider))
        if (r.parts.containsKey(p)) r.file(p),
    ];
    return files.isEmpty ? null : YfTiles.open(files: files);
  }

  final heights = open(Part.heights), satellite = open(Part.satellite), client = ref.watch(clientProvider);
  MapTiles.give('heights', (z, x, y, cancelled) async {
    final own = await (await heights)?.get_(z: z, x: x, y: y);
    if (own != null) return Piece(own);
    try {
      final b = await loadHeight(client, z, x, y, cancelled: cancelled);
      return b == null ? const NoPiece() : Piece(Uint8List.fromList(b));
    } on Object {
      return const LaterPiece();
    }
  });
  MapTiles.give('satellite', (z, x, y, cancelled) async {
    final own = await (await satellite)?.get_(z: z, x: x, y: y);
    if (own != null) return Piece(own);
    try {
      final a = await client.get(
        satelliteAddress(z, x, y),
        why: Why.layer,
        keep: const Duration(days: 90),
        cancelled: cancelled,
      );
      return a.status == 200 ? Piece(a.bytes) : const NoPiece();
    } on Object {
      return const LaterPiece();
    }
  });
});

/// Metro and tram lines in their own colours where a timetable is saved, and the tracks of the map everywhere else.
final _metro = MapLayer(
  id: 'metro',
  title: 'Metro and rail',
  icon: Ph.trainSimple,
  words: 'subway tram train lines network',
  order: 10,
  credit: 'OpenRailwayMap',
  sources: {'metro-far': pictures('metro-far', deepest: 13, lowest: 8)},
  layers: (_) => [
    // The pieces of the map know a metro line only from close by. Further out it comes from here, when there is internet.
    {
      'id': 'metro-far',
      'type': 'raster',
      'source': 'metro-far',
      'below': 'metro-edge',
      'maxzoom': 14,
      'paint': {'raster-opacity': 0.9},
    },
    {
      'id': 'metro-tracks',
      'type': 'line',
      'source': 'm',
      'source-layer': 'roads',
      'below': 'metro-edge',
      'minzoom': 9,
      'filter': [
        'in',
        ['get', 'kind_detail'],
        [
          'literal',
          ['subway', 'light_rail', 'tram', 'monorail'],
        ],
      ],
      'layout': {'line-cap': 'round', 'line-join': 'round'},
      'paint': {
        'line-color': Inks.metro,
        'line-width': [
          'interpolate',
          ['linear'],
          ['zoom'],
          9,
          1,
          15,
          4,
        ],
        'line-opacity': 0.85,
      },
    },
    {
      'id': 'train-tracks',
      'type': 'line',
      'source': 'm',
      'source-layer': 'roads',
      'below': 'metro-edge',
      'minzoom': 6,
      'filter': [
        '==',
        ['get', 'kind_detail'],
        'rail',
      ],
      'paint': {
        'line-color': Inks.rail,
        'line-width': [
          'interpolate',
          ['linear'],
          ['zoom'],
          6,
          0.6,
          15,
          3,
        ],
      },
    },
  ],
  start: (ref, hands) {
    final far = giveFrom(
      ref.read(clientProvider),
      'metro-far',
      (z, x, y) => Uri.parse('https://a.tiles.openrailwaymap.org/standard/$z/$x/$y.png'),
    );
    final sub = ref.listen(timesProvider, (_, t) async {
      final times = t.value;
      if (times == null) return hands.put('metro', collection(const []));
      try {
        final l = await times.network(classes: const [YfClass.metro, YfClass.tram, YfClass.train]);
        final stops = <String, (YfNetStop, String)>{};
        String colour(YfNetLine x) => x.vehicle.colour == null
            ? Inks.metro
            : '#${(x.vehicle.colour! & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
        for (final x in l) {
          for (final s in x.stops) {
            stops[s.name] ??= (s, colour(x));
          }
        }
        hands.put(
          'metro',
          collection([
            for (final x in l) lineOf(pointsOf(x.line), {'c': colour(x)}),
            for (final (s, c) in stops.values) pointAt((s.lon, s.lat), {'c': c, 'n': s.name}),
          ]),
        );
      } on Object catch (e) {
        Log.warn('metro', e);
      }
    }, fireImmediately: true);
    return () {
      far();
      sub.close();
      hands.put('metro', collection(const []));
    };
  },
);

/// Lines of equal height, made on the device from the heights.
final _contours = MapLayer(
  id: 'contours',
  title: 'Contour lines',
  detail: 'Every 20 m, thick ones every 100 m',
  icon: Ph.waves,
  words: 'height hill topo mountain hiking',
  order: 40,
  sources: const {
    'contours': {
      'type': 'vector',
      'tiles': ['yfgo://contours/{z}/{x}/{y}'],
      'minzoom': 11,
      'maxzoom': 14,
    },
  },
  layers: (_) => const [
    {
      'id': 'contours',
      'type': 'line',
      'source': 'contours',
      'source-layer': 'contours',
      'below': 'buildings',
      'paint': {
        'line-color': Inks.height,
        'line-opacity': 0.55,
        'line-width': [
          'case',
          [
            '==',
            ['get', 'main'],
            true,
          ],
          1.6,
          0.7,
        ],
      },
    },
    {
      'id': 'contour-heights',
      'type': 'symbol',
      'source': 'contours',
      'source-layer': 'contours',
      'below': 'road-names',
      'minzoom': 13,
      'filter': [
        '==',
        ['get', 'main'],
        true,
      ],
      'layout': {
        'symbol-placement': 'line',
        'text-field': [
          'to-string',
          ['get', 'ele'],
        ],
        'text-font': ['Bricolage'],
        'text-size': 10,
      },
      'paint': {'text-color': Inks.words, 'text-halo-color': Inks.wordsHalo, 'text-halo-width': 1.2},
    },
  ],
  start: (ref, hands) {
    MapTiles.give('contours', (z, x, y, _) async {
      final h = await ref.sure(heightsProvider.future), client = ref.read(clientProvider);
      try {
        // A piece of 12 has the heights for its smaller ones.
        final d = z > 12 ? z - 12 : 0, a = (z - d, x >> d, y >> d);
        final p = await h.missing(line: [middleOf(z, x, y)]);
        if (p.isNotEmpty) {
          final b = await loadHeight(client, a.$1, a.$2, a.$3, why: Why.layer);
          if (b != null) await h.give(z: a.$1, x: a.$2, y: a.$3, picture: b);
        }
        final out = await h.contours(z: z, x: x, y: y, step: z < 13 ? 50 : 20);
        return out == null ? const NoPiece() : Piece(out);
      } on Object catch (e) {
        Log.say('contours', '${e.runtimeType}');
        return const LaterPiece();
      }
    });
    return () => MapTiles.stop('contours');
  },
);

/// How steep the ground is, for whoever goes into snow or off the path.
final _slopes = MapLayer(
  id: 'slopes',
  title: 'Steep ground',
  detail: 'From 20 degrees on. Avalanches break loose from 30',
  icon: Ph.triangle,
  words: 'slope avalanche angle steepness hiking ski mountain',
  order: 41,
  sources: {'slopes': pictures('slopes', deepest: 14, lowest: 9)},
  layers: (_) => const [
    {
      'id': 'slopes',
      'type': 'raster',
      'source': 'slopes',
      'below': 'buildings',
      'paint': {'raster-opacity': 0.6, 'raster-resampling': 'nearest'},
    },
  ],
  start: (ref, hands) {
    MapTiles.give('slopes', (z, x, y, _) async {
      final h = await ref.sure(heightsProvider.future), client = ref.read(clientProvider);
      try {
        final d = z > 12 ? z - 12 : 0, a = (z - d, x >> d, y >> d);
        final p = await h.missing(line: [middleOf(z, x, y)]);
        if (p.isNotEmpty) {
          final b = await loadHeight(client, a.$1, a.$2, a.$3, why: Why.layer);
          if (b != null) await h.give(z: a.$1, x: a.$2, y: a.$3, picture: b);
        }
        final out = await h.slopes(z: z, x: x, y: y);
        return out == null ? const NoPiece() : Piece(out);
      } on Object catch (e) {
        Log.say('slopes', '${e.runtimeType}');
        return const LaterPiece();
      }
    });
    return () => MapTiles.stop('slopes');
  },
);

/// Dots for places of the index in the part of the map that is seen, again when it moved.
MapLayer _dots({
  required String id,
  required String title,
  required String detail,
  required String words,
  required YfFilter only,
  required int order,
  required IconData icon,
}) => MapLayer(
  id: id,
  title: title,
  detail: detail,
  icon: icon,
  words: words,
  order: order,
  sources: {
    id: {'type': 'geojson', 'data': collection(const [])},
  },
  layers: (_) => [
    {
      'id': id,
      'type': 'circle',
      'source': id,
      'paint': {
        'circle-color': Inks.stepFree,
        'circle-radius': 6,
        'circle-stroke-color': Inks.halo,
        'circle-stroke-width': 2,
      },
    },
    {
      'id': '$id-names',
      'type': 'symbol',
      'source': id,
      'minzoom': 14.5,
      'layout': {
        'text-field': ['get', 't'],
        'text-font': ['Bricolage'],
        'text-size': 12,
        'text-offset': [0, 1],
        'text-anchor': 'top',
        'text-optional': true,
      },
      'paint': {'text-color': Inks.words, 'text-halo-color': Inks.wordsHalo, 'text-halo-width': 1.6},
    },
  ],
  start: (ref, hands) {
    Timer? soon;
    var gone = false;
    Point? last;
    Future<void> look() async {
      final cam = hands.cam.value;
      if (gone || cam == null || cam.zoom < 12) return;
      if (last != null && metresBetween(last!, cam.at) < 200) return;
      last = cam.at;
      try {
        await for (final i in ref.read(areaOnlineProvider).growing(cam.at)) {
          final index = i ?? (await ref.read(engineProvider.future)).index;
          final l = await index?.near(lon: cam.at.$1, lat: cam.at.$2, only: only, within: 4000, most: 300, when: 0);
          if (gone || l == null || last != cam.at) return;
          hands
            ..put(
              id,
              collection([
                for (final (i, n) in l.indexed)
                  pointAt((n.place.lon, n.place.lat), {'id': 'd$id$i', 't': titleOf(Spot.of(n.place))}),
              ]),
            )
            ..knowAlso({for (final (i, n) in l.indexed) 'd$id$i': Spot.of(n.place)}, id);
        }
      } on Object catch (e) {
        Log.warn(id, e);
      }
    }

    void moved() {
      soon?.cancel();
      soon = Timer(const Duration(milliseconds: 500), look);
    }

    hands.cam.addListener(moved);
    moved();
    return () {
      gone = true;
      soon?.cancel();
      hands
        ..cam.removeListener(moved)
        ..knowAlso(const {}, id);
    };
  },
);

final worldLayers = <MapLayer>[
  _metro,
  _contours,
  _slopes,
  _dots(
    id: 'wheels',
    title: 'Step free places',
    detail: 'Where a wheelchair gets in',
    words: 'wheelchair access disabled pram',
    only: const YfFilter(flags: ['wheelchair'], open: false, kinds: []),
    order: 75,
    icon: Ph.wheelchair,
  ),
];
