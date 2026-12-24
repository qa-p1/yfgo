import 'dart:async';

import 'package:yf_kit/yf_kit.dart';

import '../../core/errors.dart';
import '../../core/log.dart';
import '../../core/net/client.dart';
import '../../core/point.dart';
import '../geo.dart';
import '../looks/inks.dart';
import '../yf_map.dart';
import 'layer.dart';

/// Points to ask for in a box, on a net that stays where it is when the map moves a little, so answers are kept.
List<Point> airPoints((double, double, double, double) box, {int across = 5}) {
  final (w, s, e, n) = box;
  final wide = (e < w ? e + 360 : e) - w;
  var step = 0.1;
  for (final x in const [0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 40.0]) {
    step = x;
    if (wide / x <= across) break;
  }
  final out = <Point>[];
  for (var lat = (s / step).floor() * step; lat <= n + step; lat += step) {
    for (var lon = (w / step).floor() * step; lon <= w + wide + step; lon += step) {
      if (lat.abs() > 85) continue;
      out.add((double.parse(((lon + 540) % 360 - 180).toStringAsFixed(2)), double.parse(lat.toStringAsFixed(2))));
    }
  }
  return out.length > 90 ? out.sublist(0, 90) : out;
}

/// Where the air is asked for: only points of a coarse net leave the device.
Uri airAddress(List<Point> l) => Uri.https('air-quality-api.open-meteo.com', '/v1/air-quality', {
  'latitude': [for (final p in l) p.$2].join(','),
  'longitude': [for (final p in l) p.$1].join(','),
  'current': 'european_aqi,pm2_5',
});

/// The index at each point, those without one left out. One point comes as an object, more as a list.
List<(Point, int, double)> readAir(Object? json, List<Point> asked) {
  final l = json is List ? json : [json];
  return [
    for (final (i, x) in l.indexed)
      if (i < asked.length)
        if (x case {'current': {'european_aqi': final num a}})
          (asked[i], a.round(), (((x['current'] as Map)['pm2_5'] as num?) ?? 0).toDouble()),
  ];
}

final airLayer = MapLayer(
  id: 'air',
  title: 'Air now',
  detail: 'Up to 20 is good, over 80 is bad',
  icon: Ph.wind,
  words: 'pollution dust smog quality pm aqi',
  order: 31,
  online: true,
  credit: 'Open-Meteo, CAMS',
  sources: {
    'air': {'type': 'geojson', 'data': collection(const [])},
  },
  layers: (_) => [
    {
      'id': 'air',
      'type': 'circle',
      'source': 'air',
      'below': 'road-names',
      'paint': {
        'circle-color': [
          'step',
          ['get', 'a'],
          for (final (i, c) in Inks.air.indexed) ...[if (i > 0) i * 20, c],
        ],
        'circle-radius': 92,
        'circle-blur': 0.8,
        'circle-opacity': 0.42,
        'circle-pitch-alignment': 'map',
      },
    },
    {
      'id': 'air-numbers',
      'type': 'symbol',
      'source': 'air',
      'layout': {
        'text-field': [
          'to-string',
          ['get', 'a'],
        ],
        'text-font': ['Bricolage'],
        'text-size': 15,
      },
      'paint': {'text-color': Inks.words, 'text-halo-color': Inks.wordsHalo, 'text-halo-width': 2},
    },
  ],
  start: (ref, hands) {
    Timer? rest;
    Uri? last;
    Future<void> look() async {
      if (hands.cam.value == null) return;
      final at = airPoints(hands.seen), u = airAddress(at);
      if (u == last) return;
      try {
        final a = await ref.read(clientProvider).get(u, why: Why.layer, keep: const Duration(hours: 1));
        if (a.status != 200 || !ref.mounted) return;
        last = u;
        hands.put(
          'air',
          collection([
            for (final (p, n, _) in readAir(a.json, at)) pointAt(p, {'a': n}),
          ]),
        );
      } on Object catch (e) {
        Log.say('air', AppFailure.of(e).code);
      }
    }

    void moved() {
      rest?.cancel();
      rest = Timer(const Duration(milliseconds: 600), look);
    }

    hands.cam.addListener(moved);
    if (!YfMap.plain) moved();
    return () {
      rest?.cancel();
      hands.cam.removeListener(moved);
    };
  },
);
