import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

import '../../core/clock.dart';
import '../../core/errors.dart';
import '../../core/log.dart';
import '../../core/net/client.dart';
import '../../core/png.dart';
import '../../core/words/words.dart';
import '../geo.dart';
import '../looks/inks.dart';
import '../looks/kind_colours.dart';
import '../tiles.dart';
import '../yf_map.dart';
import 'layer.dart';

/// One tile has this many squares of the net on a side. The net of a zoom holds every point of the one before, so nothing is
/// asked twice while somebody zooms in.
const _net = 4;

/// Deeper than this the net is finer than what is known: about 70 km.
const airDeepest = 6;

/// A point of the net of [z]: [i] eastward and [j] southward from the upper left corner of the world.
Point netPoint(int z, int i, int j) {
  final n = _net << z, x = (i % n) / n, y = (j / n).clamp(0.004, 0.996);
  final lat = math.atan(_sinh(math.pi * (1 - 2 * y))) * 180 / math.pi;
  return (double.parse((x * 360 - 180).toStringAsFixed(2)), double.parse(lat.toStringAsFixed(2)));
}

double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;

/// The points a tile is painted from: its own and one more on each side, so that the colours go on over its edge.
List<Point> airPoints(int z, int x, int y) => [
  for (var j = -1; j <= _net + 1; j++)
    for (var i = -1; i <= _net + 1; i++) netPoint(z, x * _net + i, y * _net + j),
];

/// Between four values the way a soft curve goes.
double _curve(double a, double b, double c, double d, double t) =>
    b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));

/// A tile as pixels: the values of [airPoints], with soft ways between them. Where a value is not known there is no colour.
Uint8List airPixels(List<double?> net, {int side = 128}) {
  assert(net.length == (_net + 3) * (_net + 3));
  final out = Uint8List(side * side * 4), mean = _known(net);
  if (mean == null) return out;
  double at(int i, int j) => net[(j + 1) * (_net + 3) + i + 1] ?? mean;
  for (var py = 0; py < side; py++) {
    final y = (py + 0.5) / side * _net, j = y.floor().clamp(0, _net - 1);
    final row = [
      for (var i = -1; i <= _net + 1; i++) _curve(at(i, j - 1), at(i, j), at(i, j + 1), at(i, j + 2), y - j),
    ];
    for (var px = 0; px < side; px++) {
      final x = (px + 0.5) / side * _net, i = x.floor().clamp(0, _net - 1);
      final v = _curve(row[i], row[i + 1], row[i + 2], row[i + 3], x - i), o = (py * side + px) * 4;
      final c = _colour(v);
      out[o] = c >> 16;
      out[o + 1] = c >> 8 & 255;
      out[o + 2] = c & 255;
      out[o + 3] = 255;
    }
  }
  return out;
}

double? _known(List<double?> l) {
  final k = [for (final v in l) ?v];
  return k.isEmpty ? null : k.reduce((a, b) => a + b) / k.length;
}

final List<int> _inks = [for (final c in Inks.air) int.parse(c.substring(1), radix: 16)];

/// The colour of a value. Each class has its own in its middle, and they flow into each other.
int _colour(double v) {
  final at = (v / 20 - 0.5).clamp(0.0, _inks.length - 1.0), i = at.floor().clamp(0, _inks.length - 2), t = at - i;
  int part(int shift) {
    final a = _inks[i] >> shift & 255, b = _inks[i + 1] >> shift & 255;
    return (a + (b - a) * t).round();
  }

  return part(16) << 16 | part(8) << 8 | part(0);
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

/// What was asked, for one hour. Several tiles ask at once, so points are gathered for a moment and asked together.
class AirNet {
  AirNet(this._get);
  final Future<List<(Point, int, double)>> Function(List<Point>) _get;
  final Map<Point, int?> _have = {};
  final Set<Point> _want = {};
  Completer<void>? _turn;
  int _hour = 0;

  /// Points in one question: the address stays short enough for every server.
  static const _most = 180;

  int? operator [](Point p) => _have[p];

  Future<List<double?>> of(List<Point> l) async {
    final hour = Clock.unix ~/ 3600;
    if (hour != _hour) {
      _hour = hour;
      _have.clear();
    }
    _want.addAll(l.where((p) => !_have.containsKey(p)));
    if (_want.isNotEmpty) await (_turn ??= _ask()).future;
    return [for (final p in l) _have[p]?.toDouble()];
  }

  Completer<void> _ask() {
    final done = Completer<void>();
    Timer(const Duration(milliseconds: 60), () async {
      final all = _want.toList();
      _want.clear();
      _turn = null;
      try {
        await Future.wait([
          for (var i = 0; i < all.length; i += _most)
            () async {
              final part = all.sublist(i, math.min(i + _most, all.length));
              final got = {for (final (p, n, _) in await _get(part)) p: n};
              for (final p in part) {
                _have[p] = got[p];
              }
            }(),
        ]);
        done.complete();
      } on Object catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done;
  }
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
    'air': {...pictures('air', size: 512, deepest: airDeepest)},
    'air-numbers': {'type': 'geojson', 'data': collection(const [])},
  },
  layers: (_) => [
    {
      'id': 'air',
      'type': 'raster',
      'source': 'air',
      'below': 'road-names',
      'paint': {
        // Among streets the map itself comes first.
        'raster-opacity': [
          'interpolate',
          ['linear'],
          ['zoom'],
          6,
          0.5,
          11,
          0.22,
        ],
        'raster-fade-duration': 300,
      },
    },
    {
      'id': 'air-numbers',
      'type': 'symbol',
      'source': 'air-numbers',
      'layout': {
        'text-field': [
          'to-string',
          ['get', 'a'],
        ],
        'text-font': ['Bricolage'],
        'text-size': 14,
        'text-padding': 14,
      },
      'paint': {'text-color': Inks.words, 'text-halo-color': Inks.wordsHalo, 'text-halo-width': 1.6},
    },
  ],
  start: (ref, hands) {
    Timer? rest;
    final net = AirNet((l) async {
      final a = await ref.read(clientProvider).get(airAddress(l), why: Why.layer, keep: const Duration(hours: 1));
      if (a.status != 200) throw AppFailure('air', 'status ${a.status}');
      return readAir(a.json, l);
    });

    /// A number where something was asked, and as many as there is room for.
    void numbers() {
      final cam = hands.cam.value;
      if (cam == null || !ref.mounted) return;
      final z = cam.zoom.floor().clamp(0, airDeepest), n = _net << z;
      final (west, south, east, north) = hands.seen;
      final wide = (east < west ? east + 360 : east) - west;
      double down(double lat) {
        final r = lat.clamp(-85.0, 85.0) * math.pi / 180;
        return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
      }

      final left = ((west + 180) / 360 * n).floor(), right = ((west + math.min(wide, 360) + 180) / 360 * n).ceil();
      final l = [
        for (var j = down(north).floor(); j <= down(south).ceil(); j++)
          for (var i = left; i <= right; i++)
            if (net[netPoint(z, i, j)] case final a?) (netPoint(z, i, j), a),
      ];
      bool inside(Point p) => p.$2 < north && p.$2 > south && (p.$1 - west) % 360 < wide;
      if (l.isNotEmpty && !l.any((x) => inside(x.$1))) {
        // Close in, all of them are beyond the edges: what they say for here stands in the upper part of the picture.
        final x = (west + wide * 0.3 + 180) / 360 * n, y = down(north - (north - south) * 0.12);
        final i = x.floor(), j = y.floor(), r = x - i, d = y - j;
        final four = [
          net[netPoint(z, i, j)],
          net[netPoint(z, i + 1, j)],
          net[netPoint(z, i, j + 1)],
          net[netPoint(z, i + 1, j + 1)],
        ];
        if (four case [final a?, final b?, final c?, final e?]) {
          final v = (a * (1 - r) + b * r) * (1 - d) + (c * (1 - r) + e * r) * d;
          l.add(((west + wide * 0.3, north - (north - south) * 0.12), v.round()));
        }
      }
      hands.put(
        'air-numbers',
        collection([
          for (final (p, a) in l) pointAt(p, {'a': a}),
        ]),
      );
    }

    void moved() {
      rest?.cancel();
      rest = Timer(const Duration(milliseconds: 250), numbers);
    }

    MapTiles.give('air', (z, x, y, _) async {
      try {
        final l = await net.of(airPoints(z, x, y));
        if (l.every((v) => v == null)) return const NoPiece();
        moved();
        return Piece(pngOf(airPixels(l), 128));
      } on Object catch (e) {
        final f = AppFailure.of(e);
        if (e is! OnlyOffline && !f.stopped) Log.say('air', f.code);
        return const LaterPiece();
      }
    });
    hands.cam.addListener(moved);
    if (!YfMap.plain) moved();
    return () {
      rest?.cancel();
      hands.cam.removeListener(moved);
      MapTiles.stop('air');
    };
  },
  control: (_) => const AirScale(),
);

/// The colours of the air with what they mean.
class AirScale extends StatelessWidget {
  const AirScale({super.key});

  @override
  Widget build(BuildContext context) {
    final words = [w('Good'), w('Fair'), w('Moderate'), w('Poor'), w('Very poor'), w('Extremely poor')];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        for (final (i, c) in Inks.air.indexed)
          Expanded(
            child: Column(
              spacing: 6,
              children: [
                Container(
                  height: 8,
                  decoration: BoxDecoration(color: colourOf(c), borderRadius: BorderRadius.circular(4)),
                ),
                Text(
                  words[i],
                  textAlign: TextAlign.center,
                  style: YfType.caption.copyWith(color: context.yf.inkSoft),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
