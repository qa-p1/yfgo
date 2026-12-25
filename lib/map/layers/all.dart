import 'package:yf_kit/yf_kit.dart';

import '../../core/net/client.dart';
import '../looks/inks.dart';
import '../yf_map.dart';
import 'layer.dart';
import 'rain.dart';

/// The layers that need nothing but the map and the internet. Those that read the saved regions are in `lib/world/layers.dart`.
final mapLayers = <MapLayer>[
  const MapLayer(
    id: 'cycle',
    title: 'Cycle paths',
    icon: Ph.bicycle,
    words: 'bike bicycle lanes',
    order: 20,
    setting: cycleSetting,
  ),
  rainLayer,
  MapLayer(
    id: 'trails',
    title: 'Marked trails',
    detail: 'For walking, with their signs',
    icon: Ph.personSimpleHike,
    words: 'hiking paths waymarked',
    order: 41,
    online: true,
    credit: 'Waymarked Trails',
    sources: {'trails': pictures('trails')},
    layers: (_) => [
      {
        'id': 'trails',
        'type': 'raster',
        'source': 'trails',
        'below': 'road-names',
        'paint': {'raster-opacity': 0.85},
      },
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'trails',
      (z, x, y) => Uri.parse('https://tile.waymarkedtrails.org/hiking/$z/$x/$y.png'),
    ),
  ),
  MapLayer(
    id: 'cycle-routes',
    title: 'Cycle routes',
    detail: 'Long ones with numbers',
    icon: Ph.path,
    words: 'bike touring waymarked',
    order: 42,
    online: true,
    credit: 'Waymarked Trails',
    sources: {'cycle-routes': pictures('cycle-routes')},
    layers: (_) => [
      {
        'id': 'cycle-routes',
        'type': 'raster',
        'source': 'cycle-routes',
        'below': 'road-names',
        'paint': {'raster-opacity': 0.85},
      },
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'cycle-routes',
      (z, x, y) => Uri.parse('https://tile.waymarkedtrails.org/cycling/$z/$x/$y.png'),
    ),
  ),
  MapLayer(
    id: 'snow',
    title: 'Ski slopes',
    detail: 'Slopes, lifts and tracks in the snow',
    icon: Ph.snowflake,
    words: 'winter piste lift snow',
    order: 44,
    online: true,
    credit: 'Waymarked Trails',
    sources: {'snow': pictures('snow')},
    layers: (_) => [
      {'id': 'snow', 'type': 'raster', 'source': 'snow', 'below': 'road-names', 'paint': <String, Object>{}},
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'snow',
      (z, x, y) => Uri.parse('https://tile.waymarkedtrails.org/slopes/$z/$x/$y.png'),
    ),
  ),
  MapLayer(
    id: 'sea',
    title: 'Sea marks',
    detail: 'Buoys, lights and harbours',
    icon: Ph.anchor,
    words: 'boat sailing water ship',
    order: 60,
    online: true,
    credit: 'OpenSeaMap',
    sources: {'sea': pictures('sea', deepest: 18, lowest: 9)},
    layers: (_) => [
      {'id': 'sea', 'type': 'raster', 'source': 'sea', 'paint': <String, Object>{}},
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'sea',
      (z, x, y) => Uri.parse('https://tiles.openseamap.org/seamark/$z/$x/$y.png'),
    ),
  ),
  MapLayer(
    id: 'railways',
    title: 'Railways',
    detail: 'Every track, with how quick it is',
    icon: Ph.train,
    words: 'train track rail speed',
    order: 61,
    online: true,
    credit: 'OpenRailwayMap',
    sources: {'railways': pictures('railways', deepest: 18)},
    layers: (_) => [
      {
        'id': 'railways',
        'type': 'raster',
        'source': 'railways',
        'below': 'road-names',
        'paint': {'raster-opacity': 0.9},
      },
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'railways',
      (z, x, y) => Uri.parse('https://a.tiles.openrailwaymap.org/standard/$z/$x/$y.png'),
    ),
  ),
  MapLayer(
    id: 'photos',
    title: 'Street photos',
    detail: 'Where somebody took pictures of the street',
    icon: Ph.camera,
    words: 'panoramax street view pictures',
    order: 70,
    online: true,
    credit: 'Panoramax',
    sources: {
      'photos': {
        'type': 'vector',
        'tiles': ['yfgo://photos/{z}/{x}/{y}'],
        'minzoom': 0,
        'maxzoom': 14,
      },
    },
    layers: (_) => [
      {
        'id': 'photo-lines',
        'type': 'line',
        'source': 'photos',
        'source-layer': 'sequences',
        'below': 'road-names',
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {
          'line-color': Inks.cycle,
          'line-width': [
            'interpolate',
            ['linear'],
            ['zoom'],
            8,
            1,
            16,
            5,
          ],
          'line-opacity': 0.75,
        },
      },
      {
        'id': 'photo-dots',
        'type': 'circle',
        'source': 'photos',
        'source-layer': 'pictures',
        'minzoom': 15.5,
        'paint': {
          'circle-color': Inks.cycle,
          'circle-radius': 4,
          'circle-stroke-color': Inks.halo,
          'circle-stroke-width': 1.5,
        },
      },
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'photos',
      (z, x, y) => Uri.parse('https://api.panoramax.xyz/api/map/$z/$x/$y.mvt'),
      keep: const Duration(days: 7),
    ),
  ),
  const MapLayer(
    id: 'houses',
    title: 'House numbers',
    detail: 'When you are close',
    icon: Ph.houseSimple,
    words: 'address number door',
    order: 80,
    setting: housesSetting,
  ),
  const MapLayer(
    id: 'borders',
    title: 'Borders',
    icon: Ph.globeSimple,
    words: 'country state line',
    order: 81,
    setting: bordersSetting,
  ),
  const MapLayer(
    id: 'terrain',
    title: 'Hills in relief',
    detail: 'Soft shading. Tilt the map and mountains rise.',
    icon: Ph.mountains,
    words: '3d terrain height mountains',
    order: 39,
    setting: terrainSetting,
  ),
];
