import 'dart:convert';

import 'package:flutter/painting.dart';

import '../core/words/words.dart';
import 'kinds.dart';
import 'looks/inks.dart';
import 'looks/kind_colours.dart';
import 'looks/look.dart';

/// Which names the map shows.
enum Names { mine, local, both }

/// What a style is made from. Two equal ones give the same style.
class StyleWish {
  const StyleWish({
    this.look = Look.calm,
    this.accent = '#0F0F11',
    this.words = 1,
    this.names = Names.mine,
    this.language = 'en',
    this.local = '',
    this.three = true,
    this.cycle = false,
    this.metro = false,
    this.houses = false,
    this.borders = true,
    this.hide = const [],
    this.terrain = false,
    this.old = false,
    this.colourBlind = false,
  });
  final Look look;
  final String accent;

  /// How much larger the words are, 1 to 2.
  final double words;
  final Names names;
  final String language;

  /// The language of the state that is seen, see [localLanguage].
  final String local;
  final bool three, cycle, metro, houses, borders, terrain, colourBlind;

  /// A map of another year lies over it: the shops and stops of today were not there.
  final bool old;

  /// Groups of places that are switched off.
  final List<String> hide;

  @override
  bool operator ==(Object other) => other is StyleWish && other._all == _all;
  @override
  int get hashCode => _all.hashCode;
  String get _all =>
      '${look.name}|${look.land}|${look.road}|$accent|$words|$names|$language|$local|$three|$cycle|$metro|$houses|$borders|$terrain|$old|$colourBlind|$hide';
}

/// The overlays that pages draw on, by name. They are in every style, so what a page put there is still there after the look
/// changes. The order in the list is not the order on the map: see [mapStyle].
const overlays = [
  'area',
  'shade',
  'reach',
  'metro',
  'alts',
  'route',
  'lines',
  'fog',
  'rain',
  'shops',
  'known',
  'dots',
  'pins',
  'planes',
  'me',
  'measure', //
];

Map<String, Object?> _collection(Object? features) => {'type': 'FeatureCollection', 'features': features ?? const []};

List<Object> _zoom(List<Object> stops) => [
  'interpolate',
  ['exponential', 1.6],
  ['zoom'],
  ...stops,
];

const _roadKind = [
  'coalesce',
  ['get', 'kind_detail'],
  ['get', 'kind'],
];
List<Object> _is(List<String> kinds) => [
  'in',
  _roadKind,
  ['literal', kinds],
];

/// Puts the colours of a look into layers that say [Inks.words] and [Inks.wordsHalo].
String tinted(String json, Look l) =>
    json.replaceAll('"${Inks.words}"', '"${l.text}"').replaceAll('"${Inks.wordsHalo}"', '"${l.halo}"');

String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Languages that are not written in Latin letters.
const _otherLetters = {
  'hi',
  'mr',
  'pa',
  'bn',
  'ta',
  'te',
  'gu',
  'ur',
  'ar',
  'ru',
  'uk',
  'th',
  'ja',
  'zh',
  'ko',
  'fa',
  'he',
  'el',
  'bg',
  'sr', //
};
bool latinReader(String language) => !_otherLetters.contains(language);

/// The name to write, by the wish of the person: `name:xx`, then the name in letters that they can read, then `name`. What is
/// in another script than the language says is a mistake in the data, so then the plain name is used. The local name is the
/// one in the language of that state, where the plain name is often English, as in India.
Object nameOf(StyleWish s) {
  const plain = ['get', 'name'];
  final own = ['get', 'name:${s.language}'], latin = latinReader(s.language);
  final local = s.local.isEmpty
      ? plain
      : [
          'coalesce',
          ['get', 'name:${s.local}'],
          plain,
        ];
  final mine = [
    'case',
    if (latin) ...[
      [
        'any',
        for (final c in const ['ا', 'ی', 'ر'])
          [
            'in',
            c,
            ['to-string', own],
          ],
      ],
      plain,
    ],
    ['has', 'name:${s.language}'],
    own,
    if (latin) ...[
      [
        'all',
        ['has', 'name:en'],
        [
          '!',
          [
            'in',
            'ا',
            [
              'to-string',
              ['get', 'name:en'],
            ],
          ],
        ],
      ],
      ['get', 'name:en'],
      ['has', 'name:yf'],
      ['get', 'name:yf'],
    ],
    plain,
  ];
  return switch (s.names) {
    Names.mine => mine,
    Names.local => local,
    Names.both => [
      'let',
      'a',
      ['to-string', mine],
      'b',
      ['to-string', local],
      [
        'case',
        [
          '==',
          ['var', 'a'],
          ['var', 'b'],
        ],
        ['var', 'a'],
        [
          'concat',
          ['var', 'a'],
          '\n',
          ['var', 'b'],
        ],
      ],
    ],
  };
}

/// The language that people write in a state, where the plain name on the map is not in it. Two letters, empty where the plain
/// name is the local one, as nearly everywhere.
String localLanguage(String country, String state) => switch (country) {
  'IN' =>
    const {
          'IN-PB': 'pa', 'IN-WB': 'bn', 'IN-TR': 'bn', 'IN-TN': 'ta', 'IN-PY': 'ta', 'IN-KL': 'ml', 'IN-KA': 'kn', //
          'IN-AP': 'te', 'IN-TG': 'te', 'IN-TS': 'te', 'IN-MH': 'mr', 'IN-GA': 'mr', 'IN-GJ': 'gu', 'IN-DH': 'gu', //
          'IN-OR': 'or', 'IN-OD': 'or', 'IN-AS': 'as', 'IN-JK': 'ur', 'IN-MN': 'mni', 'IN-MZ': 'en', 'IN-NL': 'en', //
          'IN-ML': 'en', 'IN-SK': 'ne',
        }[state] ??
        'hi',
  'PK' => 'ur',
  'LK' => 'si',
  _ => '',
};

/// Makes the whole style of the map: the look, the wishes, and what pages have drawn ([drawn], [sources], [layers]).
/// [layers] are extra layers; one with `"below": "<id>"` goes under that one.
String mapStyle(
  StyleWish s, {
  Map<String, Object?> drawn = const {},
  Map<String, Map<String, Object?>> sources = const {},
  List<Map<String, Object?>> layers = const [],
}) {
  final c = s.look, big = s.words, dark = c.dark;
  const font = ['Bricolage'];
  final name = nameOf(s);
  Map<String, Object?> v(
    String id,
    String type,
    String layer,
    Map<String, Object?> paint, [
    Map<String, Object?> more = const {},
  ]) => {'id': id, 'type': type, 'source': 'm', 'source-layer': layer, 'paint': paint, ...more};
  const round = {'line-cap': 'round', 'line-join': 'round'};
  List<Map<String, Object?>> road(String id, Object filter, List<double> w, String colour, String edge, double from) =>
      [
        v(
          id == '' ? '' : '$id-edge',
          'line',
          'roads',
          {
            'line-color': edge,
            'line-width': _zoom([for (var i = 0; i < w.length; i++) i.isOdd ? w[i] + (w[i] > 3 ? 2 : 1) : w[i]]),
          },
          {'filter': filter, 'minzoom': from, 'layout': round},
        ),
        v(
          id,
          'line',
          'roads',
          {'line-color': colour, 'line-width': _zoom(w)},
          {'filter': filter, 'minzoom': from, 'layout': round},
        ),
      ];
  Map<String, Object?> text(Object colour, [double halo = 1.6]) => {
    'text-color': colour,
    'text-halo-color': c.halo,
    'text-halo-width': halo,
    'text-halo-blur': 0.4,
  };
  final show = Words.rightToLeft;
  final kinds = [
    for (final k in Kinds.all)
      if (k.osm.isNotEmpty && k.group != 'area') k,
  ];
  Object byKind(String Function(Kind k) of, String other) => kinds.isEmpty
      ? other
      : [
          'match',
          ['get', 'kind'],
          for (final k in _once(kinds)) ...[k.$2, of(k.$1)],
          other,
        ];
  final hidden = {
    for (final k in kinds)
      if (s.hide.contains(k.group)) ...k.osm,
  }.toList();
  // Railways and cycle ways keep apart from streets also for eyes that do not see red or green.
  final cycle = s.colourBlind ? '#0072B2' : '#1E9E63';
  final slow = s.colourBlind ? '#D55E00' : '#E4573D', quick = s.colourBlind ? '#0072B2' : '#12A37A';

  final all = <Map<String, Object?>>[
    {
      'id': 'background',
      'type': 'background',
      // The sea has its own shape in the pieces. What is not loaded yet looks like land without anything on it.
      'paint': {'background-color': c.land},
    },
    v('earth', 'fill', 'earth', {'fill-color': c.land}),
    v(
      'green',
      'fill',
      'landuse',
      {'fill-color': c.green, 'fill-opacity': 0.95},
      {
        'filter': _is(const [
          'park',
          'garden',
          'nature_reserve',
          'forest',
          'wood',
          'grass',
          'grassland',
          'golf_course',
          'recreation_ground', //
          'cemetery', 'village_green', 'meadow', 'scrub', 'pitch', 'playground', 'protected_area', 'national_park', //
          'farmland', 'orchard', 'dog_park', 'allotments',
        ]),
      },
    ),
    v(
      'water',
      'fill',
      'water',
      {'fill-color': c.water},
      {
        'filter': [
          '==',
          ['geometry-type'],
          'Polygon',
        ],
      },
    ),
    v(
      'stream',
      'line',
      'water',
      {
        'line-color': c.water,
        'line-width': _zoom([8, 0.6, 16, 4]),
      },
      {
        'filter': [
          '==',
          ['geometry-type'],
          'LineString',
        ],
      },
    ),
    if (c.satellite)
      {
        'id': 'satellite',
        'type': 'raster',
        'source': 'satellite',
        'paint': {'raster-fade-duration': 120},
      },
    if (s.terrain)
      {
        'id': 'hills',
        'type': 'hillshade',
        'source': 'heights',
        'paint': {
          'hillshade-exaggeration': 0.35,
          'hillshade-shadow-color': dark ? '#000000' : '#5A6470',
          'hillshade-highlight-color': dark ? '#3A4656' : '#FFFFFF',
          'hillshade-accent-color': c.edge,
        },
      },
    if (s.borders)
      v('border', 'line', 'boundaries', {
        'line-color': c.rail,
        'line-width': 1,
        'line-dasharray': [3, 2],
      }),
    {
      'id': 'area',
      'type': 'fill',
      'source': 'area',
      'paint': {
        'fill-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'fill-opacity': [
          'coalesce',
          ['get', 'o'],
          0.16,
        ],
      },
    },
    {
      'id': 'area-edge',
      'type': 'line',
      'source': 'area',
      'filter': ['has', 'edge'],
      'layout': round,
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'line-width': [
          'coalesce',
          ['get', 'edge'],
          3,
        ],
      },
    },
    v(
      'buildings',
      'fill',
      'buildings',
      {
        // The colour that they have when they stand up, so nothing changes when the map tilts.
        'fill-color': s.three && !c.satellite ? c.top : c.build,
        'fill-outline-color': s.three && !c.satellite ? c.build : c.edge,
        'fill-opacity': c.satellite ? 0 : _zoom([13.5, 0, 14.5, 1]),
      },
      {
        'minzoom': 13.5,
        'filter': [
          'all',
          [
            '==',
            ['geometry-type'],
            'Polygon',
          ],
          [
            '!=',
            ['get', 'kind'],
            'address',
          ],
        ],
      },
    ),
    {
      'id': 'shade',
      'type': 'fill',
      'source': 'shade',
      'paint': {'fill-color': dark ? '#000000' : '#2B3A55', 'fill-opacity': 0.3, 'fill-antialias': false},
    },
    v(
      'path',
      'line',
      'roads',
      {
        'line-color': s.cycle
            ? [
                'case',
                _is(const ['cycleway']),
                cycle,
                c.path,
              ]
            : c.path,
        'line-width': _zoom([14, 0.6, 18, 3.5]),
        'line-dasharray': [2, 1.2],
      },
      {
        'filter': _is(const [
          'footway',
          'path',
          'pedestrian',
          'steps',
          'cycleway',
          'track',
          'sidewalk',
          'crossing',
          'corridor',
          'bridleway',
        ]),
        'minzoom': 14,
      },
    ),
    v(
      'rail',
      'line',
      'roads',
      {
        'line-color': c.rail,
        'line-width': _zoom([11, 0.8, 17, 3]),
      },
      {
        'filter': [
          '==',
          ['get', 'kind'],
          'rail',
        ],
        'minzoom': 11,
      },
    ),
    v(
      'rail-dash',
      'line',
      'roads',
      {
        'line-color': c.land,
        'line-width': _zoom([13, 0.3, 17, 1.6]),
        'line-dasharray': [3, 3],
      },
      {
        'filter': [
          '==',
          ['get', 'kind'],
          'rail',
        ],
        'minzoom': 13,
      },
    ),
    ...road(
      'small',
      _is(const ['unclassified', 'residential', 'living_street', 'service', 'alley', 'busway', 'driveway']),
      const [12, 0.4, 14, 1.6, 16, 6, 18, 18],
      c.road,
      c.edge,
      13,
    ),
    ...road(
      'middle',
      _is(const ['secondary', 'secondary_link', 'tertiary', 'tertiary_link']),
      const [10, 0.5, 13, 2.2, 15, 6, 18, 26],
      c.road,
      c.edge,
      11,
    ),
    ...road(
      'large',
      _is(const ['motorway', 'motorway_link', 'trunk', 'trunk_link', 'primary', 'primary_link']),
      const [6, 0.6, 11, 1.8, 13, 3.4, 15, 8, 18, 32],
      c.big,
      c.bigEdge,
      6,
    ),
    if (s.cycle)
      v(
        'cycle',
        'line',
        'roads',
        {
          'line-color': cycle,
          'line-width': _zoom([12, 1.4, 16, 4]),
        },
        {
          'filter': _is(const ['cycleway']),
          'minzoom': 11,
          'layout': round,
        },
      ),
    {
      'id': 'reach',
      'type': 'line',
      'source': 'reach',
      'layout': {'line-cap': 'round'},
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          [
            'interpolate',
            ['linear'],
            ['get', 'k'],
            0,
            quick,
            0.35,
            '#8CC63F',
            0.65,
            '#F6B73C',
            1,
            slow,
          ],
        ],
        'line-width': _zoom([12, 1.4, 15, 4, 18, 12]),
        'line-opacity': 0.85,
      },
    },
    {
      'id': 'metro-edge',
      'type': 'line',
      'source': 'metro',
      'filter': [
        '==',
        ['geometry-type'],
        'LineString',
      ],
      'layout': round,
      'paint': {
        'line-color': c.halo,
        'line-width': _zoom([11, 5, 15, 10]),
      },
    },
    {
      'id': 'metro',
      'type': 'line',
      'source': 'metro',
      'filter': [
        '==',
        ['geometry-type'],
        'LineString',
      ],
      'layout': round,
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          '#2F6FED',
        ],
        'line-width': _zoom([11, 3, 15, 6]),
      },
    },
    {
      'id': 'alts',
      'type': 'line',
      'source': 'alts',
      'layout': round,
      'paint': {
        'line-color': dark ? '#7F8DA0' : '#8B98A8',
        'line-width': _zoom([11, 3, 15, 6, 18, 12]),
        'line-opacity': 0.75,
      },
    },
    if (s.three)
      v(
        'buildings-3d',
        'fill-extrusion',
        'buildings',
        {
          'fill-extrusion-color': c.top,
          'fill-extrusion-height': _zoom([
            14,
            0,
            15,
            [
              'coalesce',
              ['get', 'height'],
              7,
            ],
          ]),
          'fill-extrusion-base': [
            'coalesce',
            ['get', 'min_height'],
            0,
          ],
          // Anything under 1 costs a second picture of the whole screen in every frame.
          'fill-extrusion-opacity': c.satellite ? 0.6 : 1,
        },
        {
          'minzoom': 14,
          // Seen from straight above they are flat, and cost nothing: [MapHands] shows them as soon as the map tilts.
          'layout': {'visibility': 'none'},
          'filter': [
            'all',
            [
              '==',
              ['geometry-type'],
              'Polygon',
            ],
            [
              '!=',
              ['get', 'kind'],
              'address',
            ],
          ],
        },
      ),
    // Under the way: a name must not cut a hole into it.
    v('road-names', 'symbol', 'roads', text(c.text, 1.8), {
      'minzoom': 12.6,
      'filter': ['has', 'name'],
      'layout': {
        'symbol-placement': 'line',
        'text-field': name,
        'text-font': font,
        'text-size': _zoom([12.5, 10 * big, 18, 15 * big]),
        'text-max-angle': 32,
        'symbol-spacing': 210,
        // Large streets have their name first.
        'symbol-sort-key': [
          'match',
          ['get', 'kind'],
          'highway',
          0,
          'major_road',
          1,
          'minor_road',
          3,
          4,
        ],
      },
    }),
    {
      'id': 'route-edge',
      'type': 'line',
      'source': 'route',
      'filter': [
        '!=',
        ['get', 'dash'],
        1,
      ],
      'layout': round,
      'paint': {
        'line-color': dark ? '#0B0E13' : '#FFFFFF',
        'line-width': _zoom([11, 6.5, 15, 12, 18, 24]),
      },
    },
    {
      'id': 'route',
      'type': 'line',
      'source': 'route',
      'filter': [
        '!=',
        ['get', 'dash'],
        1,
      ],
      'layout': round,
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'line-width': _zoom([11, 4, 15, 8, 18, 17]),
      },
    },
    {
      'id': 'route-dots',
      'type': 'line',
      'source': 'route',
      'filter': [
        '==',
        ['get', 'dash'],
        1,
      ],
      'layout': {'line-cap': 'round'},
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'line-width': _zoom([11, 3, 15, 6, 18, 11]),
        'line-dasharray': [0.1, 1.7],
      },
    },
    {
      'id': 'lines',
      'type': 'line',
      'source': 'lines',
      'layout': round,
      'paint': {
        'line-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'line-width': [
          'coalesce',
          ['get', 'w'],
          4,
        ],
        'line-opacity': [
          'coalesce',
          ['get', 'o'],
          1,
        ],
      },
    },
    {
      'id': 'fog',
      'type': 'fill',
      'source': 'fog',
      'paint': {'fill-color': dark ? '#05070A' : '#5E6B7C', 'fill-opacity': 0.78, 'fill-antialias': false},
    },
    {
      'id': 'rain',
      'type': 'circle',
      'source': 'rain',
      'paint': {
        'circle-color': [
          'coalesce',
          ['get', 'c'],
          '#3D86C6',
        ],
        'circle-radius': [
          'interpolate',
          ['exponential', 2],
          ['zoom'],
          10,
          [
            '*',
            [
              'coalesce',
              ['get', 'r'],
              500,
            ],
            0.012,
          ],
          16,
          [
            '*',
            [
              'coalesce',
              ['get', 'r'],
              500,
            ],
            0.768,
          ],
        ],
        'circle-blur': 0.9,
        'circle-opacity': 0.75,
      },
    },
    v('water-names', 'symbol', 'water', text(c.waterText, 1), {
      'filter': ['has', 'name'],
      'layout': {
        'text-field': name,
        'text-font': font,
        'text-size': 12.5 * big,
        'text-letter-spacing': 0.06,
        'text-max-width': 7,
      },
    }),
    if (s.houses)
      v('houses', 'symbol', 'buildings', text(c.text, 1.2), {
        'minzoom': 17,
        'filter': ['has', 'addr_housenumber'],
        'layout': {
          'text-field': ['get', 'addr_housenumber'],
          'text-font': font,
          'text-size': 11 * big,
        },
      }),
    // Businesses of the open lists, under the places of the map: `world/shops.dart` puts them here when the map rests.
    {
      'id': 'shops',
      'type': 'symbol',
      'source': 'shops',
      'minzoom': 14.5,
      'layout': {
        'icon-image': [
          'concat',
          'k-',
          ['get', 'kind'],
        ],
        'icon-size': _zoom([15, 0.62, 17, 0.8]),
        // They come sorted. A key would make the map draw each one by itself.
        'text-field': ['get', 'n'],
        'text-font': font,
        'text-size': _zoom([15, 10.5 * big, 18, 12.5 * big]),
        'text-variable-anchor': ['left', 'right', 'top', 'bottom'],
        'text-radial-offset': 1.1,
        'text-justify': 'auto',
        'text-max-width': 8,
        'text-optional': true,
        'icon-padding': 6,
      },
      'paint': text(['get', if (dark) 'night' else 'day'], 1.9),
    },
    v('places-of-interest', 'symbol', 'pois', text(byKind((k) => hex(kindText(k.colour, dark: dark)), c.text), 1.7), {
      'minzoom': 12,
      'filter': [
        'all',
        ['has', 'name'],
        [
          '<=',
          [
            'coalesce',
            ['get', 'min_zoom'],
            16,
          ],
          [
            '+',
            ['zoom'],
            0.35,
          ],
        ],
        if (hidden.isNotEmpty)
          [
            '!',
            [
              'in',
              ['get', 'kind'],
              ['literal', hidden],
            ],
          ],
      ],
      'layout': {
        'icon-image': byKind((k) => 'k-${k.id}', 'k-place'),
        'icon-size': _zoom([12, 0.62, 16, 0.86]),
        // What more people know comes first: large and named things have a lower `min_zoom`.
        'symbol-sort-key': [
          'coalesce',
          ['get', 'min_zoom'],
          16,
        ],
        'text-field': [
          'step',
          ['zoom'],
          '',
          13.6,
          name,
        ],
        'text-font': font,
        'text-size': _zoom([13, 11 * big, 17, 13 * big]),
        'text-variable-anchor': ['left', 'right', 'top', 'bottom'],
        'text-radial-offset': 1.15,
        'text-justify': 'auto',
        'text-max-width': 8,
        'text-optional': true,
        'icon-padding': 7,
      },
    }),
    // Over the signs: a street says where you are, so its name comes before the tenth shop.
    // Places that many people know, over everything of the same size: `world/known.dart` puts them here when the map rests.
    {
      'id': 'known',
      'type': 'symbol',
      'source': 'known',
      'layout': {
        'icon-image': [
          'concat',
          'k-',
          ['get', 'kind'],
        ],
        'icon-size': _zoom([10, 0.7, 16, 1]),
        'text-field': ['get', 'n'],
        'text-font': font,
        'text-size': _zoom([10, 11.5 * big, 16, 14.5 * big]),
        'text-variable-anchor': ['left', 'right', 'top', 'bottom'],
        'text-radial-offset': 1.25,
        'text-justify': 'auto',
        'text-max-width': 8,
        'text-optional': true,
        'icon-padding': 5,
      },
      'paint': text(['get', if (dark) 'night' else 'day'], 1.9),
    },
    v('area-names', 'symbol', 'places', text(c.text, 2), {
      'maxzoom': 15.5,
      'filter': ['has', 'name'],
      'layout': {
        'text-field': name,
        'text-font': font,
        'text-size': [
          'interpolate',
          ['linear'],
          ['zoom'],
          2,
          11 * big,
          6,
          [
            'case',
            _is(const ['city', 'country']),
            16 * big,
            12.5 * big,
          ],
          12,
          [
            'case',
            _is(const ['city', 'country']),
            18 * big,
            14 * big,
          ],
        ],
        'symbol-sort-key': [
          'coalesce',
          ['get', 'min_zoom'],
          14,
        ],
        'text-max-width': 7,
        'text-letter-spacing': 0.01,
        'text-padding': 8,
      },
    }),
    {
      'id': 'metro-stations',
      'type': 'circle',
      'source': 'metro',
      'filter': [
        '==',
        ['geometry-type'],
        'Point',
      ],
      'paint': {
        'circle-color': '#ffffff',
        'circle-stroke-color': [
          'coalesce',
          ['get', 'c'],
          '#2F6FED',
        ],
        'circle-stroke-width': _zoom([11, 1.6, 15, 3.5]),
        'circle-radius': _zoom([11, 2, 15, 5.5]),
      },
    },
    {
      'id': 'metro-names',
      'type': 'symbol',
      'source': 'metro',
      'filter': [
        '==',
        ['geometry-type'],
        'Point',
      ],
      'minzoom': 12,
      'layout': {
        'text-field': [
          'coalesce',
          ['get', 'n'],
          '',
        ],
        'text-font': font,
        'text-size': 12.5 * big,
        'text-anchor': show ? 'right' : 'left',
        'text-offset': [show ? -0.9 : 0.9, 0],
        'text-max-width': 7,
      },
      'paint': text(dark ? '#ffffff' : '#111111', 2),
    },
    {
      'id': 'measure',
      'type': 'line',
      'source': 'measure',
      'layout': round,
      'paint': {
        'line-color': c.text,
        'line-width': 2.5,
        'line-dasharray': [1.2, 1.6],
      },
    },
    {
      'id': 'dots',
      'type': 'circle',
      'source': 'dots',
      'paint': {
        'circle-color': [
          'coalesce',
          ['get', 'c'],
          s.accent,
        ],
        'circle-radius': [
          'coalesce',
          ['get', 'r'],
          7,
        ],
        'circle-stroke-color': dark ? '#121416' : '#ffffff',
        'circle-stroke-width': 2.5,
      },
    },
    {
      'id': 'dot-names',
      'type': 'symbol',
      'source': 'dots',
      'layout': {
        'text-field': [
          'coalesce',
          ['get', 't'],
          '',
        ],
        'text-font': font,
        'text-size': 12.5 * big,
        'text-offset': [0, 1.1],
        'text-anchor': 'top',
        'text-max-width': 9,
      },
      'paint': text(c.text, 2),
    },
    {
      'id': 'planes',
      'type': 'symbol',
      'source': 'planes',
      'layout': {
        'icon-image': 'plane',
        'icon-rotate': [
          'coalesce',
          ['get', 'd'],
          0,
        ],
        'icon-rotation-alignment': 'map',
        'icon-allow-overlap': true,
        'text-field': [
          'coalesce',
          ['get', 'n'],
          '',
        ],
        'text-font': font,
        'text-size': 12,
        'text-offset': [0, 1.4],
        'text-anchor': 'top',
        'text-optional': true,
      },
      'paint': text(c.text, 2),
    },
    {
      'id': 'me-far',
      'type': 'circle',
      'source': 'me',
      'filter': ['has', 'off'],
      'paint': {
        'circle-color': s.accent,
        'circle-opacity': 0.12,
        'circle-radius': [
          'interpolate',
          ['exponential', 2],
          ['zoom'],
          10,
          [
            '*',
            ['get', 'off'],
            0.0068,
          ],
          20,
          [
            '*',
            ['get', 'off'],
            6.9,
          ],
        ],
        'circle-pitch-alignment': 'map',
      },
    },
    {
      'id': 'me',
      'type': 'symbol',
      'source': 'me',
      'layout': {
        'icon-image': [
          'coalesce',
          ['get', 'icon'],
          'me',
        ],
        'icon-rotate': [
          'coalesce',
          ['get', 'd'],
          0,
        ],
        'icon-rotation-alignment': 'map',
        'icon-pitch-alignment': 'map',
        'icon-allow-overlap': true,
        'icon-ignore-placement': true,
      },
    },
    {
      'id': 'pins',
      'type': 'symbol',
      'source': 'pins',
      'layout': {
        'icon-image': [
          'coalesce',
          ['get', 'icon'],
          'pin-place',
        ],
        'icon-anchor': 'bottom',
        'icon-allow-overlap': true,
        'icon-size': [
          'coalesce',
          ['get', 's'],
          1,
        ],
        'symbol-sort-key': [
          'coalesce',
          ['get', 'k'],
          0,
        ],
        'text-field': [
          'coalesce',
          ['get', 't'],
          '',
        ],
        'text-font': font,
        'text-size': 13 * big,
        'text-anchor': 'top',
        'text-offset': [0, 0.3],
        'text-optional': true,
        'text-max-width': 9,
      },
      'paint': text(c.text, 2),
    },
  ];
  if (s.old) {
    for (final l in all) {
      if (_today.contains(l['id'])) l['layout'] = {...?l['layout'] as Map?, 'visibility': 'none'};
    }
  }
  for (final l in layers) {
    final below = l['below'], add = {...l}..remove('below');
    final i = below == null ? -1 : all.indexWhere((x) => x['id'] == below);
    i < 0 ? all.add(add) : all.insert(i, add);
  }

  return tinted(
    jsonEncode({
      'version': 8,
      'light': {
        'anchor': 'map',
        'position': [1.3, 210, 40],
        'intensity': dark ? 0.15 : 0.32,
        'color': '#ffffff',
      },
      'sky': {
        'sky-color': dark ? '#0E1622' : '#A9D3F5',
        'horizon-color': dark ? '#26354A' : '#E9F3FA',
        'fog-color': dark ? '#171C24' : '#EEF2F5',
        'sky-horizon-blend': 0.7,
        'horizon-fog-blend': 0.6,
        'fog-ground-blend': 0.8,
        'atmosphere-blend': 0,
      },
      if (s.terrain) 'terrain': {'source': 'heights', 'exaggeration': 1.2},
      'glyphs': 'yfgo://letters/{fontstack}/{range}.pbf',
      'sources': {
        'm': {
          'type': 'vector',
          'tiles': ['yfgo://map/{z}/{x}/{y}'],
          'minzoom': 0,
          'maxzoom': 15,
        },
        if (c.satellite)
          'satellite': {
            'type': 'raster',
            'tiles': ['yfgo://satellite/{z}/{x}/{y}'],
            'tileSize': 256,
            'maxzoom': 14,
          },
        if (s.terrain)
          'heights': {
            'type': 'raster-dem',
            'tiles': ['yfgo://heights/{z}/{x}/{y}'],
            'tileSize': 512,
            'maxzoom': 12,
            'encoding': 'terrarium',
          },
        for (final o in overlays)
          o: {
            'type': 'geojson',
            'data': drawn[o] ?? _collection(null),
            'tolerance': 0.2,
            if (o == 'route') 'lineMetrics': true,
          },
        ...sources,
      },
      'layers': all,
    }),
    c,
  );
}

/// Each name of OpenStreetMap once, with the first kind that has it.
/// What is there today, and may not have been in another year.
const _today = {'shops', 'known', 'places-of-interest', 'road-names', 'houses'};

Iterable<(Kind, Object)> _once(List<Kind> kinds) sync* {
  final seen = <String>{};
  for (final k in kinds) {
    final l = [
      for (final o in k.osm)
        if (seen.add(o)) o,
    ];
    if (l.isNotEmpty) yield (k, l);
  }
}
