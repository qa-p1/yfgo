import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/net/client.dart';
import '../looks/inks.dart';
import 'layer.dart';

/// The year of the old map.
final oldYear = NotifierProvider<OldYear, int>(OldYear.new);

class OldYear extends Notifier<int> {
  @override
  int build() => 1947;
  void put(int y) => state = y;
}

/// Things that were there in a year: `start_decdate` and `end_decdate` are years with parts, and may be missing.
List<Object> inYear(int year) => [
  'all',
  [
    '<=',
    [
      'coalesce',
      ['get', 'start_decdate'],
      -9999,
    ],
    year + 0.99,
  ],
  [
    '>=',
    [
      'coalesce',
      ['get', 'end_decdate'],
      9999,
    ],
    year,
  ],
];

/// The layers of an old map, over all of ours: paper, water, land in use, streets, rails, houses, borders and names.
List<Map<String, Object?>> oldStyle(int year) {
  final was = inYear(year);
  Map<String, Object?> l(
    String id,
    String type,
    String source,
    Map<String, Object?> paint, {
    List<Object>? also,
    Map<String, Object?>? layout,
    double? from,
  }) => {
    'id': 'old-$id',
    'type': type,
    'source': 'old',
    'source-layer': source,
    'below': 'reach',
    'filter': also == null ? was : [...was, also],
    'paint': paint,
    'layout': ?layout,
    'minzoom': ?from,
  };
  List<Object> name(double size) => [
    'interpolate',
    ['linear'],
    ['zoom'],
    4,
    size * 0.8,
    16,
    size * 1.15,
  ];
  const halo = {'text-halo-color': Inks.oldHalo, 'text-halo-width': 1.8};
  Map<String, Object?> words(Object size, {bool line = false}) => {
    'text-field': ['get', 'name'],
    'text-font': ['Bricolage'],
    'text-size': size,
    if (line) 'symbol-placement': 'line',
  };
  return [
    {
      'id': 'old-paper',
      'type': 'background',
      'below': 'reach',
      'paint': {'background-color': Inks.oldPaper},
    },
    l('land', 'fill', 'landuse_areas', {'fill-color': Inks.oldLand, 'fill-opacity': 0.7}),
    l('water', 'fill', 'water_areas', {'fill-color': Inks.oldWater}),
    l('rivers', 'line', 'water_lines', {'line-color': Inks.oldWater, 'line-width': 1.4}),
    l('houses', 'fill', 'buildings', {'fill-color': Inks.oldHouse, 'fill-outline-color': Inks.oldEdge}, from: 13),
    l(
      'streets-edge',
      'line',
      'transport_lines',
      {
        'line-color': Inks.oldEdge,
        'line-width': [
          'interpolate',
          ['exponential', 1.6],
          ['zoom'],
          8,
          0.8,
          16,
          9,
        ],
      },
      layout: {'line-cap': 'round'},
      from: 8,
    ),
    l(
      'streets',
      'line',
      'transport_lines',
      {
        'line-color': Inks.oldStreet,
        'line-width': [
          'interpolate',
          ['exponential', 1.6],
          ['zoom'],
          8,
          0.4,
          16,
          7,
        ],
      },
      layout: {'line-cap': 'round'},
      from: 8,
    ),
    l(
      'rails',
      'line',
      'transport_lines',
      {
        'line-color': Inks.oldRail,
        'line-width': 1.4,
        'line-dasharray': [4, 2],
      },
      also: [
        '==',
        ['get', 'class'],
        'railway',
      ],
    ),
    l('borders', 'line', 'land_ohm_lines', {
      'line-color': Inks.oldBorder,
      'line-width': [
        'interpolate',
        ['linear'],
        ['zoom'],
        2,
        0.8,
        10,
        2.4,
      ],
      'line-dasharray': [4, 1.5],
    }),
    l(
      'street-names',
      'symbol',
      'transport_lines',
      {'text-color': Inks.oldWords, ...halo},
      layout: words(name(12), line: true),
      from: 13,
    ),
    l('sights', 'symbol', 'landuse_points', {'text-color': Inks.oldSight, ...halo}, layout: words(name(12)), from: 13),
    l('towns', 'symbol', 'place_points_centroids', {'text-color': Inks.oldTown, ...halo}, layout: words(name(15))),
    l('lands', 'symbol', 'land_ohm_centroids', {'text-color': Inks.oldBorder, ...halo}, layout: words(name(17))),
  ];
}

Uri oldAddress(int z, int x, int y) => Uri.parse('https://vtiles.openhistoricalmap.org/maps/osm/$z/$x/$y.pbf');

const oldSource = {
  'old': {
    'type': 'vector',
    'tiles': ['yfgo://old/{z}/{x}/{y}'],
    'minzoom': 0,
    'maxzoom': 14,
  },
};

final oldMaps = MapLayer(
  id: 'old',
  title: 'Old map',
  detail: 'Of a year that you choose',
  icon: Ph.clockCounterClockwise,
  words: 'history past year borders',
  order: 90,
  online: true,
  credit: 'OpenHistoricalMap',
  start: (ref, hands) {
    final end = giveFrom(ref.read(clientProvider), 'old', oldAddress);
    var on = <String>[];
    Future<void> draw(int year) async {
      final l = oldStyle(year);
      if (on.isNotEmpty) await hands.removeLayers(const [], on);
      on = [for (final x in l) '${x['id']}'];
      await hands.addLayers(oldSource, l);
    }

    final sub = ref.listen(oldYear, (_, y) => draw(y), fireImmediately: true);
    return () {
      sub.close();
      hands.removeLayers(['old'], on);
      end();
    };
  },
);
