import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:maplibre/maplibre.dart' as ml;

import '../core/frames.dart';
import '../core/log.dart';
import '../core/sheet/covered.dart';
import '../core/spot.dart';
import 'geo.dart';
import 'looks/look.dart';
import 'style.dart';

/// Where the map looks.
class Cam {
  const Cam(this.at, this.zoom, {this.bearing = 0, this.pitch = 0});
  final Point at;
  final double zoom, bearing, pitch;

  @override
  bool operator ==(Object other) =>
      other is Cam && other.at == at && other.zoom == zoom && other.bearing == bearing && other.pitch == pitch;
  @override
  int get hashCode => Object.hash(at, zoom, bearing, pitch);
}

/// What was under the finger.
class MapTap {
  const MapTap(this.at, this.on, {this.long = false, this.what = const []});
  final Point at;

  /// Where on the screen.
  final Offset on;
  final bool long;

  /// The things of the map there, topmost first.
  final List<MapThing> what;
}

/// Something that the map draws: a place, a pin, a station.
class MapThing {
  const MapThing(this.layer, this.about, this.at, {this.id, this.spot});
  final String layer;

  /// Its number in the map data: what the index has as the id of a place.
  final int? id;

  /// The place of a pin or a dot that a page put there.
  final Spot? spot;
  final Map<String, Object?> about;
  final Point? at;
}

enum Follow { off, centre, turn, tilt }

/// A pin. [icon] is a kind (`cafe`), a number (`3`) or `flag`.
class Pin {
  const Pin(this.at, {this.icon = 'place', this.text = '', this.id = '', this.size = 1, this.order = 0, this.spot});
  final Point at;
  final String icon, text, id;
  final double size;
  final int order;

  /// Opens when somebody taps the pin.
  final Spot? spot;
}

/// Everything a page may do with the map. What is put on it stays there when the look changes, until it is wiped.
class MapHands extends ChangeNotifier {
  MapHands() {
    cam.addListener(_moves);
  }
  ml.MapController? _map;
  ml.StyleController? _style;
  final Map<String, Map<String, Object?>> _drawn = {};
  final Map<String, Map<String, Object?>> _sources = {};
  final List<Map<String, Object?>> _layers = [];

  /// Where the map looks, on every frame in which it moves.
  final ValueNotifier<Cam?> cam = ValueNotifier(null);

  /// Only its turn, whole degrees: a map that is pulled does not turn.
  final ValueNotifier<double> bearing = ValueNotifier(0);

  /// Where it looks once it rests.
  final ValueNotifier<Cam?> resting = ValueNotifier(null);
  Timer? _rests;

  void _moves() {
    final c = cam.value;
    bearing.value = (c?.bearing ?? 0).roundToDouble();
    if ((c?.pitch ?? 0) > 1) _tall(true);
    _rests?.cancel();
    _rests = Timer(const Duration(milliseconds: 120), () {
      resting.value = c;
      if ((c?.pitch ?? 0) <= 1) _tall(false);
    });
  }

  /// Houses stand up when the map is tilted. From straight above they would look the same and cost a third of the work.
  bool _isTall = false;
  void _tall(bool on, {bool anew = false}) {
    if (_isTall == on && !anew) return;
    _isTall = on;
    try {
      _style?.layers['buildings-3d']?.visible = on;
    } on Object catch (e) {
      Log.warn('map', e);
    }
  }

  /// It moves because of a finger, and not by itself.
  late final ValueNotifier<bool> byHand = ValueNotifier(false)..addListener(() => moved = true);

  /// Somebody moved it since the app started: a finger, or a page that shows something.
  bool moved = false;

  /// Pictures a second while the map only follows, to spare the battery. Null: as many as the screen shows.
  final ValueNotifier<int?> rate = ValueNotifier(null);
  final ValueNotifier<Follow> follow = ValueNotifier(Follow.off);

  /// What lies over the lower part of the map: the sheet. And on the left: the panel of a computer.
  final ValueNotifier<EdgeInsets> covered = ValueNotifier(EdgeInsets.zero);
  final _taps = StreamController<MapTap>.broadcast();

  /// Taps that no tool took.
  Stream<MapTap> get taps => _taps.stream;

  /// A tool sets this to get all taps itself. It gives back whether it took it.
  bool Function(MapTap tap)? onTap;

  bool get ready => _style != null;
  ml.MapController? get engine => _map;

  // Told by the map widget.

  /// What was drawn when the map widget made the style that is loading now.
  Map<String, Object?>? _made;
  static Map<String, Object?>? _data(Map<String, Object?> source) => source['data'] as Map<String, Object?>?;
  Look _look = Look.calm;
  void made(Look look) {
    _look = look;
    _made = {..._drawn, for (final x in _sources.entries) x.key: ?_data(x.value)};
  }

  void attach(ml.MapController map) => _map = map;
  void styleIs(ml.StyleController? style) {
    _style = style;
    if (style != null) {
      _tall(_isTall, anew: true);
      // What was put or taken while the style was loading.
      final was = _made;
      for (final e in {..._drawn, for (final x in _sources.entries) x.key: ?_data(x.value)}.entries) {
        if (_late.containsKey(e.key) || (was != null && !identical(was[e.key], e.value))) _send(e.key, e.value);
      }
      for (final o in overlays) {
        if (was != null && was.containsKey(o) && !_drawn.containsKey(o)) _send(o, collection(const []));
      }
      _late.clear();
      addLayers(const {}, [..._layers]);
      notifyListeners();
    }
  }

  final Map<String, Map<String, Object?>> _late = {};
  void detach(ml.MapController map) {
    if (_map != map) return;
    _map = null;
    _style = null;
  }

  void tapped(MapTap t) {
    if (onTap?.call(t) ?? false) return;
    _taps.add(t);
  }

  Map<String, Object?> get drawn => _drawn;
  Map<String, Map<String, Object?>> get sources => _sources;
  List<Map<String, Object?>> get layers => _layers;

  // The camera.

  static ml.Geographic _geo(Point p) => ml.Geographic(lon: p.$1, lat: p.$2);

  /// Goes there: a short flight for what is near, a quick jump for what is far, as `docs/design.md` says.
  Future<void> fly(Point to, {double? zoom, double? bearing, double? pitch, bool quick = false}) async {
    final m = _map;
    final now = cam.value;
    moved = true;
    if ((pitch ?? 0) > 1) _tall(true);
    cam.value = Cam(
      to,
      zoom ?? now?.zoom ?? 15,
      bearing: bearing ?? now?.bearing ?? 0,
      pitch: pitch ?? now?.pitch ?? 0,
    );
    if (m == null) return;
    final update = ml.CameraUpdate.position(center: _geo(to), zoom: zoom, bearing: bearing, pitch: pitch);
    await _go(update, now == null || quick ? 0 : _time(now.at, to));
  }

  /// Shows all of these points in the part of the map that is not covered.
  Future<void> fit(
    List<Point> points, {
    double most = 17,
    double margin = 44,
    double? pitch,
    bool quick = false,
  }) async {
    if (points.isEmpty) return;
    moved = true;
    if (points.length == 1) return fly(points.first, zoom: math.min(most, 16), pitch: pitch, quick: quick);
    final now = cam.value;
    final update = ml.CameraUpdate.points(
      [for (final p in points) _geo(p)],
      margin: EdgeInsets.all(margin),
      maxZoom: most,
      bearing: 0,
      pitch: pitch ?? 0,
    );
    if (_map == null) {
      final x = points.map((p) => p.$1), y = points.map((p) => p.$2);
      cam.value = Cam((
        (x.reduce(math.min) + x.reduce(math.max)) / 2,
        (y.reduce(math.min) + y.reduce(math.max)) / 2,
      ), 13);
      return;
    }
    await _go(update, now == null || quick ? 0 : _time(now.at, points.first));
  }

  static int _time(Point a, Point b) => metresBetween(a, b) > 80000 ? 0 : 620;

  bool still = false;
  int _flight = 0;

  /// A sheet that is still on its way covers another part of the map than it will: a flight waits until it rests, half a
  /// second at most.
  Future<void> _calm() async {
    for (var i = 0, same = 0; i < 40 && same < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      same = Covered.now.value == Covered.rest.value ? same + 1 : 0;
    }
  }

  Future<void> _go(ml.CameraUpdate to, int time) async {
    if (_map == null) return;
    rate.value = null;
    final mine = ++_flight;
    if (time > 0) await _calm();
    final m = _map;
    if (m == null || mine != _flight) return; // a newer one counts
    try {
      if (time == 0 || still) {
        await m.moveCamera(to);
      } else {
        await m.animateCamera(
          to,
          animation: ml.CameraAnimation.ease(duration: Duration(milliseconds: time)),
        );
      }
    } on Object catch (e) {
      Log.warn('map', e); // the map went away in the middle of a flight
    }
  }

  /// Follows something every second or so, in one smooth move, with [pictures] a second.
  Future<void> glide(Point to, {double? zoom, double? bearing, double? pitch, int time = 950, int? pictures}) async {
    rate.value = pictures;
    if (_map == null) {
      final c = cam.value;
      cam.value = Cam(to, zoom ?? c?.zoom ?? 15, bearing: bearing ?? c?.bearing ?? 0, pitch: pitch ?? c?.pitch ?? 0);
      return;
    }
    await _map
        ?.animateCamera(
          ml.CameraUpdate.position(center: _geo(to), zoom: zoom, bearing: bearing, pitch: pitch),
          animation: ml.CameraAnimation.ease(
            duration: Duration(milliseconds: time),
            curve: const Cubic(0, 0, 1, 1),
          ),
        )
        .then((_) {}, onError: (Object e) => Log.warn('map', e));
  }

  /// Closer or further at once, for a finger that slides.
  void pull(double levels) {
    final c = cam.value;
    if (c != null) _go(ml.CameraUpdate.position(zoom: (c.zoom + levels).clamp(0, 22)), 0).ignore();
  }

  Future<void> zoomBy(double levels) async {
    final c = cam.value;
    if (c != null) await _go(ml.CameraUpdate.position(zoom: (c.zoom + levels).clamp(0, 22)), 200);
  }

  /// The box that is seen: west, south, east, north. West is more than east over the line of 180 degrees.
  (double, double, double, double) get seen {
    final m = _map;
    if (m != null && _style != null) {
      final b = m.getVisibleBounds();
      return (b.west, b.south, b.east, b.north);
    }
    final c = cam.value ?? const Cam((77.21795, 28.63165), 14);
    final half = 180 / math.pow(2, c.zoom);
    return (c.at.$1 - half, math.max(-85, c.at.$2 - half), c.at.$1 + half, math.min(85, c.at.$2 + half));
  }

  /// The middle of the part that is not covered.
  Point get middle => cam.value?.at ?? const (77.21795, 28.63165);

  Offset? onScreen(Point p) => _style == null ? null : _map?.toScreenLocation(_geo(p));
  Point? under(Offset o) {
    if (_style == null) return plain == null ? null : _guess(o, plain!);
    final g = _map?.toLngLat(o);
    return g == null ? null : (g.lon, g.lat);
  }

  /// The size of the field that tests have in place of the map. There north is up and nothing covers it.
  Size? plain;
  Point _guess(Offset o, Size s) {
    final c = cam.value ?? const Cam((77.21795, 28.63165), 15), per = 360 / (512 * math.pow(2, c.zoom));
    return (
      c.at.$1 + (o.dx - s.width / 2) * per,
      c.at.$2 - (o.dy - s.height / 2) * per * math.cos(c.at.$2 * math.pi / 180),
    );
  }

  // Drawing.

  /// Puts GeoJSON on one of [overlays].
  void put(String overlay, Map<String, Object?> data) {
    assert(overlays.contains(overlay) || _sources.containsKey(overlay), 'there is no overlay "$overlay"');
    if (_sources.containsKey(overlay)) {
      _sources[overlay] = {..._sources[overlay]!, 'data': data};
    } else {
      _drawn[overlay] = data;
    }
    _style == null ? _late[overlay] = data : _send(overlay, data);
  }

  Future<void> _send(String overlay, Map<String, Object?> data) async {
    Frames.count('sent $overlay');
    try {
      await _style?.sources.updateGeoJsonData(overlay, ml.GeoJsonData.json(data));
    } on Object catch (e) {
      Log.warn('map', e);
    }
  }

  void line(String overlay, List<Point> l, {String? colour, double? width, bool dots = false}) => put(
    overlay,
    collection([
      if (l.length > 1) lineOf(l, {'c': ?colour, 'w': ?width, if (dots) 'dash': 1}),
    ]),
  );
  void shape(String overlay, List<List<Point>> rings, {String? colour, double? filled, double? edge}) => put(
    overlay,
    collection([
      if (rings.isNotEmpty) shapeOf(rings, {'c': ?colour, 'o': ?filled, 'edge': ?edge}),
    ]),
  );

  /// Where somebody is going: the flag among the pins, or the only pin. An arrow points there when it is out of sight.
  final ValueNotifier<Point?> goal = ValueNotifier(null);

  /// A page may clear the map while it goes away, when nothing may be built: so this comes a moment later.
  void _aim(Point? p) => scheduleMicrotask(() {
    if (!_gone) goal.value = p;
  });
  bool _gone = false;

  void mark(List<Pin> pins) {
    _aim(pins.where((p) => p.icon == 'flag').firstOrNull?.at ?? (pins.length == 1 ? pins.first.at : null));
    _spots
      ..removeWhere((k, _) => !k.startsWith('d'))
      ..addAll({for (final p in pins) p.id: ?p.spot});
    put(
      'pins',
      collection([
        for (final p in pins)
          pointAt(p.at, {'icon': 'pin-${p.icon}', 't': p.text, 'id': p.id, 's': p.size, 'k': -p.order}),
      ]),
    );
  }

  final Map<String, Spot> _spots = {};

  /// Which places the dots are, by the `id` that is written in them. It begins with `d`.
  void know(Map<String, Spot> dots) => _spots
    ..removeWhere((k, _) => k.startsWith('d'))
    ..addAll(dots);

  final Map<String, Map<String, Spot>> _others = {};

  /// The same for the dots of a layer, which stay when a page draws its own. [owner] is the layer. Without dots it forgets.
  void knowAlso(Map<String, Spot> dots, String owner) => dots.isEmpty ? _others.remove(owner) : _others[owner] = dots;

  Spot? _spotOf(String id) => _spots[id] ?? _others.values.map((m) => m[id]).nonNulls.firstOrNull;

  /// Takes everything off, or only these.
  void wipe([
    List<String> which = const [
      'area',
      'reach',
      'shade',
      'alts',
      'route',
      'lines',
      'dots',
      'pins',
      'rain',
      'planes',
      'measure',
      'fog',
    ],
  ]) {
    for (final o in which) {
      if (_drawn.containsKey(o)) {
        put(o, collection(const []));
        _drawn.remove(o);
        if (o == 'pins') _aim(null);
      }
    }
  }

  /// Adds a source and its layers, for a [MapLayer]. A layer with `"below": "<id>"` goes under that one.
  Future<void> addLayers(Map<String, Map<String, Object?>> sources, List<Map<String, Object?>> layers) async {
    _sources.addAll(sources);
    for (final l in layers) {
      _layers.removeWhere((x) => x['id'] == l['id']);
      _layers.add(l);
    }
    final s = _style;
    if (s == null) return;
    try {
      for (final e in {...sources, ..._sources}.entries) {
        if (s.sources[e.key] == null) await s.sources.add(ml.Source.fromJson(e.key, e.value));
      }
      for (final l in layers) {
        if (s.layers[l['id']! as String] == null) {
          final below = l['below'] as String?;
          await s.layers.add(
            ml.StyleLayer.fromJson(
              (jsonDecode(tinted(jsonEncode(l), _look)) as Map).cast<String, Object?>()..remove('below'),
            ),
            belowLayerId: below != null && s.layers[below] != null ? below : null,
          );
        }
      }
    } on Object catch (e) {
      Log.warn('map', e);
    }
  }

  Future<void> removeLayers(Iterable<String> sources, Iterable<String> layers) async {
    _layers.removeWhere((l) => layers.contains(l['id']));
    sources.forEach(_sources.remove);
    final s = _style;
    if (s == null) return;
    try {
      for (final l in layers) {
        if (s.layers[l] != null) await s.layers.remove(l);
      }
      for (final o in sources) {
        if (s.sources[o] != null) await s.sources.remove(o);
      }
    } on Object catch (e) {
      Log.warn('map', e);
    }
  }

  /// What the map draws at a point of the screen, topmost first.
  Future<List<MapThing>> thingsAt(Offset o, {double around = 14, List<String>? layers}) async {
    final m = _map;
    if (m == null || _style == null) return const [];
    try {
      final l = await m.queryRenderedFeatures(
        ml.QueryGeometry.rect(Rect.fromCircle(center: o, radius: around)),
        layerIds: layers,
      );
      return [
        for (final f in l)
          MapThing(
            f.layerId ?? '',
            f.properties.cast<String, Object?>(),
            switch (f.geometry) {
              ml.Point(:final position) => (position.x.toDouble(), position.y.toDouble()),
              _ => null,
            },
            id: switch (f.id) {
              final int i => i,
              final num n => n.toInt(),
              final String s => int.tryParse(s),
              _ => null,
            },
            spot: _spotOf('${f.properties['id']}'),
          ),
      ];
    } on Object catch (e) {
      Log.warn('map', e);
      return const [];
    }
  }

  /// The map as a PNG, without the pages over it.
  Future<List<int>?> picture({double scale = 2}) async => _map?.takeSnapshot(pixelRatio: scale);

  @override
  void dispose() {
    _rests?.cancel();
    _taps.close();
    bearing.dispose();
    resting.dispose();
    cam.dispose();
    byHand.dispose();
    rate.dispose();
    follow.dispose();
    covered.dispose();
    goal.dispose();
    _gone = true;
    super.dispose();
  }
}
