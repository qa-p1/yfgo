import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/point.dart';
import '../world/area_online.dart';

/// Places of some kinds where no region is saved, from our own world files, as they come: the best known ones first, then all of
/// them. Null when there is no way to know.
Stream<List<YfNear>?> nearOnline(WidgetRef ref, Point at, YfFilter only) async* {
  await for (final index in ref.read(areaOnlineProvider).growing(at)) {
    yield await index?.near(lon: at.$1, lat: at.$2, only: only, within: 8000, most: 60, when: Clock.unix);
  }
}
