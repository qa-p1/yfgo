import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/net_picture.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';

/// The person's own key for Mapillary. Without one only Panoramax is asked.
const mapillaryKey = Setting('keys.mapillary', '');

/// One photo of a street.
class StreetPhoto {
  const StreetPhoto({
    required this.id,
    required this.at,
    required this.small,
    required this.large,
    required this.date,
    this.heading,
    this.by = '',
    this.licence = '',
    this.round = false,
    this.source = 'Panoramax',
  });
  final String id, small, large, by, licence, source;
  final Point at;

  /// As it says: `2024-05-01T…`.
  final String date;

  /// Where the camera looked, in degrees.
  final double? heading;

  /// It goes all around.
  final bool round;
  DateTime? get day => DateTime.tryParse(date);
}

class StreetPhotos {
  const StreetPhotos(this.client, {this.key = ''});
  final YfClient client;
  final String key;

  /// Photos within so many metres, the nearest first.
  Future<List<StreetPhoto>> near(Point at, {int metres = 60, int most = 30}) async {
    final out = <StreetPhoto>[];
    AppFailure? why;
    try {
      final a = await client.get(
        Uri.https('api.panoramax.xyz', '/api/search', {
          'place_position': '${at.$1.toStringAsFixed(6)},${at.$2.toStringAsFixed(6)}',
          'place_distance': '0-$metres',
          'limit': '$most',
        }),
        why: Why.picture,
        keep: const Duration(days: 7),
      );
      if (a.status == 200) out.addAll(readPanoramax(a.json));
    } on Object catch (x) {
      final e = AppFailure.of(x);
      why = e;
    }
    if (out.isEmpty && key.isNotEmpty) {
      final dy = metres / 110540, dx = metres / (111320 * math.cos(at.$2 * math.pi / 180));
      final a = await client.get(
        Uri.https('graph.mapillary.com', '/images', {
          'access_token': key,
          'fields': 'id,computed_geometry,captured_at,compass_angle,is_pano,thumb_256_url,thumb_1024_url,creator',
          'bbox': '${at.$1 - dx},${at.$2 - dy},${at.$1 + dx},${at.$2 + dy}',
          'limit': '$most',
        }),
        why: Why.picture,
      );
      if (a.status == 200) out.addAll(readMapillary(a.json));
    }
    if (out.isEmpty && why != null) throw why;
    return out..sort((a, b) => metresBetween(a.at, at).compareTo(metresBetween(b.at, at)));
  }

  static List<StreetPhoto> readPanoramax(Object? json) {
    final l = json is Map ? json['features'] : null;
    if (l is! List) return const [];
    final out = <StreetPhoto>[];
    for (final f in l.whereType<Map>()) {
      final c = (f['geometry'] as Map?)?['coordinates'], p = f['properties'], s = f['assets'];
      if (c is! List || c.length < 2 || p is! Map || s is! Map) continue;
      String asset(String k) => '${(s[k] as Map?)?['href'] ?? ''}';
      final small = asset('thumb'), large = asset('sd').isNotEmpty ? asset('sd') : asset('hd');
      if (small.isEmpty || large.isEmpty) continue;
      final who = (f['providers'] as List?)?.whereType<Map>().lastOrNull?['name'] ?? p['geovisio:producer'] ?? '';
      final lens = p['pers:interior_orientation'];
      out.add(
        StreetPhoto(
          id: '${f['id']}',
          at: ((c[0] as num).toDouble(), (c[1] as num).toDouble()),
          small: small,
          large: large,
          date: '${p['datetime'] ?? ''}',
          heading: (p['view:azimuth'] as num?)?.toDouble(),
          by: '$who',
          licence: '${p['license'] ?? ''}',
          round: lens is Map && (lens['field_of_view'] as num? ?? 0) >= 360,
        ),
      );
    }
    return out;
  }

  static List<StreetPhoto> readMapillary(Object? json) {
    final l = json is Map ? json['data'] : null;
    if (l is! List) return const [];
    return [
      for (final f in l.whereType<Map>())
        if ((f['computed_geometry'] as Map?)?['coordinates'] case final List c)
          if (f['thumb_1024_url'] != null)
            StreetPhoto(
              id: '${f['id']}',
              at: ((c[0] as num).toDouble(), (c[1] as num).toDouble()),
              small: '${f['thumb_256_url'] ?? f['thumb_1024_url']}',
              large: '${f['thumb_1024_url']}',
              date: f['captured_at'] is num
                  ? DateTime.fromMillisecondsSinceEpoch(
                      (f['captured_at'] as num).toInt(),
                      isUtc: true,
                    ).toIso8601String()
                  : '',
              heading: (f['compass_angle'] as num?)?.toDouble(),
              by: '${(f['creator'] as Map?)?['username'] ?? ''}',
              licence: 'CC BY-SA 4.0',
              round: f['is_pano'] == true,
              source: 'Mapillary',
            ),
    ];
  }
}

final streetProvider = FutureProvider.autoDispose.family<List<StreetPhoto>, Point>(
  (ref, at) => StreetPhotos(ref.watch(clientProvider), key: ref.watch(setting(mapillaryKey))).near(at),
);

/// The next photo when somebody walks on: the one that lies most in this direction, 4 to 45 m away, and not older than needed.
StreetPhoto? nextPhoto(StreetPhoto from, double heading, List<StreetPhoto> all) {
  StreetPhoto? best;
  var most = 0.0;
  for (final p in all) {
    final d = metresBetween(from.at, p.at);
    if (p.id == from.id || d < 3 || d > 45) continue;
    final off = ((bearingTo(from.at, p.at) - heading + 540) % 360 - 180).abs();
    if (off > 50) continue;
    final turn = p.round || p.heading == null ? 0.0 : ((p.heading! - heading + 540) % 360 - 180).abs();
    final s = 1.6 - off / 60 - (d - 9).abs() / 45 - turn / 200;
    if (s > most) (best, most) = (p, s);
  }
  return best;
}

/// Walk along street photos, with the date of each one.
class StreetPage extends ConsumerStatefulWidget {
  const StreetPage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<StreetPage> createState() => _StreetPageState();
}

class _StreetPageState extends ConsumerState<StreetPage> with OnMap {
  final Map<String, StreetPhoto> _all = {};
  StreetPhoto? _now;
  AppFailure? _failure;
  bool _busy = true;
  double _look = 0;

  @override
  List<String> get overlays => const ['pins', 'dots', 'lines'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(widget.spot.at, first: true));
  }

  Future<void> _load(Point at, {bool first = false}) async {
    try {
      var l = await ref.read(streetProvider(at).future);
      if (!mounted) return;
      if (l.isEmpty && first) {
        l = await StreetPhotos(ref.read(clientProvider), key: ref.read(setting(mapillaryKey))).near(at, metres: 250);
      }
      if (!mounted) return;
      for (final p in l) {
        _all[p.id] = p;
      }
      setState(() => _busy = false);
      if (first && l.isNotEmpty) {
        // The first one looks at the place where it can.
        final to = l.take(8).toList()..sort((a, b) => _offPlace(a).compareTo(_offPlace(b)));
        _go(to.first);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          if (_now == null) _failure = AppFailure.of(e);
        });
      }
    }
  }

  double _offPlace(StreetPhoto p) =>
      p.round || p.heading == null ? 0 : ((bearingTo(p.at, widget.spot.at) - p.heading! + 540) % 360 - 180).abs();

  void _go(StreetPhoto p) {
    setState(() {
      _now = p;
      _look = p.heading ?? _look;
    });
    redraw();
    hands.glide(p.at, time: 400);
    // The ones after it are looked up before they are wanted.
    _load(p.at);
  }

  @override
  void drawOnMap() {
    final n = _now;
    hands
      ..mark([Pin(widget.spot.at, icon: widget.spot.kind, size: 0.8)])
      ..put(
        'dots',
        collection([
          for (final p in _all.values) pointAt(p.at, {'r': p.id == n?.id ? 9 : 4}),
        ]),
      )
      ..put(
        'lines',
        collection([
          if (n != null) lineOf([n.at, goFrom(n.at, _look, 22)], {'w': 5}),
        ]),
      );
  }

  @override
  Widget build(BuildContext context) {
    final n = _now, a = MaterialLocalizations.of(context);
    Widget walk(IconData icon, String label, double turn) {
      final to = n == null ? null : nextPhoto(n, _look + turn, _all.values.toList());
      return YfIconButton(
        icon: icon,
        label: label,
        color: context.yf.surface,
        onTap: to == null ? null : () => _go(to),
      );
    }

    return MapPage(
      head: PageTop(w('Street photos')),
      children: [
        if (_busy && n == null) const _Field(),
        if (_failure != null)
          CalmCard(
            _failure!.say,
            icon: Ph.info,
            action: w('Try again'),
            onAction: () {
              setState(() {
                _failure = null;
                _busy = true;
              });
              _load(widget.spot.at, first: true);
            },
          ),
        if (!_busy && n == null && _failure == null)
          CalmCard(
            w('Nobody has photographed this street for everyone yet.'),
            icon: Ph.camera,
            detail: w('The photos are from Panoramax, where anybody can add some.'),
          ),
        if (n != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(YfRadii.picture),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (n.round)
                    _Round(
                      n,
                      key: ValueKey(n.id),
                      onLook: (d) {
                        _look = d;
                        redraw();
                      },
                    )
                  else
                    InteractiveViewer(
                      key: ValueKey(n.id),
                      maxScale: 5,
                      child: NetPicture(n.large, label: w('Photo of the street')),
                    ),
                  if (n.day != null)
                    PositionedDirectional(
                      start: 12,
                      top: 12,
                      child: YfPill(a.formatMediumDate(n.day!) + ', ${n.day!.year}', onPicture: true),
                    ),
                ],
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 14,
            children: [
              walk(Ph.arrowLeft, w('Go left'), -90),
              walk(Ph.arrowUp, w('Go on'), 0),
              walk(Ph.arrowDown, w('Go back'), 180),
              walk(Ph.arrowRight, w('Go right'), 90),
            ],
          ),
          PlainRow.underText(
            context,
            [n.source, if (n.by.isNotEmpty) n.by, if (n.licence.isNotEmpty) n.licence].join(', '),
          ),
        ],
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field();
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 4 / 3,
    child: DecoratedBox(
      decoration: BoxDecoration(color: context.yf.surface, borderRadius: BorderRadius.circular(YfRadii.picture)),
    ),
  );
}

/// A photo that goes all around: a finger turns it.
class _Round extends StatefulWidget {
  const _Round(this.photo, {super.key, required this.onLook});
  final StreetPhoto photo;
  final ValueChanged<double> onLook;
  @override
  State<_Round> createState() => _RoundState();
}

class _RoundState extends State<_Round> {
  double _x = 0;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // All 360 degrees are twice as wide as the picture is high. The part between the feet and the sky is shown.
      final h = box.maxHeight * 1.7, wide = h * 2;
      double wrap(double v) => ((v % wide) + wide) % wide;
      final left = wrap(wide / 2 - box.maxWidth / 2 + _x);
      return GestureDetector(
        onHorizontalDragUpdate: (d) {
          setState(() => _x -= d.delta.dx);
          widget.onLook(((widget.photo.heading ?? 0) + _x / wide * 360 + 720) % 360);
        },
        child: Stack(
          children: [
            for (final k in const [-1, 0, 1])
              Positioned(
                left: -left + k * wide,
                top: (box.maxHeight - h) / 2,
                width: wide,
                height: h,
                child: NetPicture(widget.photo.large, label: w('Photo all around'), fit: BoxFit.fill),
              ),
          ],
        ),
      );
    },
  );
}

/// Street photos where the map looks, for "All tools" and search.
class StreetHere extends ConsumerWidget {
  const StreetHere({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => StreetPage(spot: Spot(at: ref.read(mapProvider).middle));
}
