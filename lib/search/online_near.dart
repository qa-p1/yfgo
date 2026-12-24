import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/point.dart';
import '../world/area_online.dart';

/// Places of some kinds where no region is saved, from our own world files. Null when there is no way to know.
Future<List<YfNear>?> nearOnline(WidgetRef ref, Point at, YfFilter only) async {
  final index = await ref.read(areaOnlineProvider).index(at);
  if (index == null) return null;
  return index.near(
    lon: at.$1,
    lat: at.$2,
    only: only,
    within: 8000,
    most: 60,
    when: DateTime.now().millisecondsSinceEpoch ~/ 1000,
  );
}
