import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/words/words.dart';
import 'area_online.dart';
import 'regions.dart';

/// The streets around a point: from a saved map, else the ones around it are loaded now.
Future<YfRoads> streetsAt(WidgetRef ref, Point at) async {
  final online = ref.read(areaOnlineProvider);
  var e = await ref.read(engineProvider.future);
  if (!e.covers(at, Part.routes)) {
    await online.roads([at]).timeout(const Duration(seconds: 20), onTimeout: () => false);
    if (!ref.context.mounted) throw const AppFailure('stopped', '');
    e = await ref.read(engineProvider.future);
  }
  if (e.roads == null || !e.covers(at, Part.routes)) {
    throw AppFailure(
      'no-streets',
      w('The streets here cannot be loaded now. With a saved map it works without internet.'),
    );
  }
  return e.roads!;
}

/// Places of some kinds around a point, the nearest first. Empty when nobody can say.
Future<List<YfNear>> placesAt(
  WidgetRef ref,
  Point at, {
  List<String> kinds = const [],
  List<String> flags = const [],
  double within = 2500,
  int most = 200,
  bool whole = true,
}) async {
  final index = await ref.read(areaOnlineProvider).index(at, whole: whole);
  return await index?.near(
        lon: at.$1,
        lat: at.$2,
        only: YfFilter(flags: flags, open: false, kinds: kinds),
        within: within,
        most: most,
        when: Clock.unix,
      ) ??
      const [];
}

/// The same as it comes: in a large city the best known ones first, and then all.
Stream<List<YfNear>> placesComing(
  WidgetRef ref,
  Point at, {
  List<String> kinds = const [],
  List<String> flags = const [],
  double within = 2500,
  int most = 200,
}) async* {
  final only = YfFilter(flags: flags, open: false, kinds: kinds);
  await for (final index in ref.read(areaOnlineProvider).growing(at)) {
    yield await index?.near(lon: at.$1, lat: at.$2, only: only, within: within, most: most, when: Clock.unix) ??
        const [];
  }
}

const _nature = {
  'peak',
  'beach',
  'lake',
  'island',
  'waterfall',
  'forest',
  'spring',
  'cave',
  'fort',
  'viewpoint',
  'nature_reserve',
  'trail', //
  'camp_site', 'hut', 'water', 'garden', 'park',
};

/// Lists of shops put travel agencies and juice bars among beaches and hills. What lies in nature is believed only when the map or
/// the encyclopedia knows it.
bool realNature(YfPlace p) => !_nature.contains(p.kind) || p.source != 'overture' || p.wikidata.isNotEmpty;
