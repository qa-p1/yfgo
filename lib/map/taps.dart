import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/location.dart';
import '../core/point.dart';
import '../core/spot.dart';
import 'hands.dart';
import 'kinds.dart';
import 'yf_map.dart';

/// Taps that no page took: one on a sign opens its place, a long one anywhere drops a pin with the address and every code.
class MapTaps extends ConsumerStatefulWidget {
  const MapTaps({super.key, required this.at});
  final String at;
  @override
  ConsumerState<MapTaps> createState() => _MapTapsState();
}

class _MapTapsState extends ConsumerState<MapTaps> {
  StreamSubscription<MapTap>? _taps;

  @override
  void initState() {
    super.initState();
    _taps = ref.read(mapProvider).taps.listen(_tap);
  }

  @override
  void dispose() {
    _taps?.cancel();
    super.dispose();
  }

  void _tap(MapTap t) {
    if (!mounted || widget.at.startsWith('/guide') || widget.at.startsWith('/car')) return;
    if (t.long) HapticFeedback.mediumImpact();
    // Your own dot lies over everything else.
    if (_onMe(t.at)) {
      if (!t.long) HapticFeedback.selectionClick();
      if (!widget.at.startsWith('/here')) context.push('/here');
      return;
    }
    final s = t.long ? Spot(at: t.at) : spotOf(t);
    if (s != null) context.push('/place', extra: s);
  }

  /// Whether a finger is on the sign that says where you are.
  bool _onMe(Point at) {
    final me = ref.read(meProvider).at, cam = ref.read(mapProvider).cam.value;
    return me != null && cam != null && metresBetween(me, at) < 26 * metresAPixel(at.$2, cam.zoom);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// How many metres one point of the screen covers.
double metresAPixel(double lat, double zoom) => 78271.5 * math.cos(lat * math.pi / 180) / math.pow(2, zoom);

/// The place under a finger, or null when there is only street and land.
Spot? spotOf(MapTap t) {
  for (final x in t.what) {
    if (x.spot != null) return x.spot;
  }
  for (final x in t.what) {
    if (!const {'places-of-interest', 'area-names'}.contains(x.layer)) continue;
    final name = '${x.about['name'] ?? ''}';
    if (name.isEmpty) continue;
    final raw = '${x.about['kind_detail'] ?? x.about['kind'] ?? ''}', base = '${x.about['kind'] ?? ''}';
    return Spot(
      at: x.at ?? t.at,
      name: name,
      names: {
        for (final e in x.about.entries)
          if (e.key.startsWith('name:') && e.value is String) e.key.substring(5): e.value! as String,
      },
      kind: (Kinds.ofOsm(raw) ?? Kinds.ofOsm(base))?.id ?? 'place',
      id: x.id,
      source: 'openstreetmap',
    );
  }
  return null;
}
