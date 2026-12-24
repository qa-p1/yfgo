import '../core/bridge/api/guide.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';

/// Things that people see and know at a corner.
const seenAtCorners = [
  'worship',
  'temple',
  'mosque',
  'church',
  'gurdwara',
  'synagogue',
  'monument',
  'fort',
  'museum',
  'theatre',
  'cinema', //
  'hotel',
  'restaurant',
  'cafe',
  'fast_food',
  'bank',
  'fuel',
  'police',
  'post_office',
  'metro',
  'market',
  'mall',
  'school',
  'library', 'embassy', 'park', 'fountain', 'supermarket', 'pharmacy', 'hospital', 'sight', 'bakery',
];

/// Named places near the corners of a way, for "left after the temple". [corners] is longitude, latitude, and so on.
Future<List<YfLandmark>> landmarksAt(YfIndex index, List<double> corners, {int most = 80}) async {
  final out = <int, YfLandmark>{};
  for (var i = 0; i + 1 < corners.length && i < most * 2; i += 2) {
    for (final n in await index.near(
      lon: corners[i],
      lat: corners[i + 1],
      only: const YfFilter(flags: [], open: false, kinds: seenAtCorners),
      within: 90,
      most: 8,
      when: Clock.unix,
    )) {
      final p = n.place;
      if (p.name.isEmpty || p.name.split(' ').length > 4) continue;
      out[p.id] = YfLandmark(name: p.name, lon: p.lon, lat: p.lat, known: p.known);
    }
  }
  return out.values.toList();
}
