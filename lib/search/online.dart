import '../core/net/client.dart';
import '../core/point.dart';
import '../core/spot.dart';
import '../map/kinds.dart';

/// Places from the internet, for where no saved region is. Photon while typing, Nominatim only for a whole address after
/// return was pressed, as its terms ask.
class OnlineSearch {
  const OnlineSearch(this.client);
  final YfClient client;

  static const _photonSpeaks = {'en', 'de', 'fr'};

  Future<List<Spot>> photon(String words, Point near, String language, Future<void> cancelled) async {
    // Where to look is sent as coarse as a town: about 10 km.
    final (lon, lat) = rounded(near.$1, near.$2);
    final a = await client.get(
      Uri.https('photon.komoot.io', '/api/', {
        'q': words,
        'lat': '$lat',
        'lon': '$lon',
        'limit': '10',
        if (_photonSpeaks.contains(language)) 'lang': language,
      }),
      why: Why.search,
      limit: const Duration(seconds: 8),
      cancelled: cancelled,
    );
    return a.status == 200 ? readPhoton(a.json) : const [];
  }

  Future<List<Spot>> nominatim(String words, Point near, String language) async {
    final (lon, lat) = rounded(near.$1, near.$2);
    final a = await client.get(
      Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': words,
        'format': 'jsonv2',
        'limit': '8',
        'addressdetails': '1',
        'accept-language': language,
        'viewbox': '${lon - 1},${lat + 1},${lon + 1},${lat - 1}',
      }),
      why: Why.search,
      keep: const Duration(days: 7),
      limit: const Duration(seconds: 10),
    );
    return a.status == 200 ? readNominatim(a.json) : const [];
  }

  static List<Spot> readPhoton(Object? json) {
    final out = <Spot>[];
    if (json is! Map || json['features'] is! List) return out;
    for (final f in (json['features']! as List).whereType<Map>()) {
      final c = (f['geometry'] as Map?)?['coordinates'], p = f['properties'];
      if (c is! List || c.length < 2 || p is! Map) continue;
      String s(String k) => p[k] is String ? p[k]! as String : '';
      final street = [s('street'), s('housenumber')].where((x) => x.isNotEmpty).join(' ');
      final name = s('name').isNotEmpty ? s('name') : street;
      if (name.isEmpty) continue;
      out.add(
        Spot(
          at: ((c[0] as num).toDouble(), (c[1] as num).toDouble()),
          name: name,
          kind: _kind(s('osm_key'), s('osm_value')),
          id: _id(s('osm_type'), p['osm_id']),
          street: street,
          area: _where([s('district'), s('city'), s('state'), s('country')], name),
          source: 'openstreetmap',
        ),
      );
    }
    return out;
  }

  static List<Spot> readNominatim(Object? json) {
    if (json is! List) return const [];
    final out = <Spot>[];
    for (final p in json.whereType<Map>()) {
      final lat = double.tryParse('${p['lat']}'), lon = double.tryParse('${p['lon']}');
      if (lat == null || lon == null) continue;
      final all = '${p['display_name'] ?? ''}'.split(', ');
      final own = p['name'] is String ? p['name']! as String : '';
      final name = own.isNotEmpty ? own : all.take(2).join(', ');
      final type = '${p['osm_type'] ?? ''}';
      out.add(
        Spot(
          at: (lon, lat),
          name: name,
          kind: _kind('${p['category'] ?? ''}', '${p['type'] ?? ''}'),
          id: _id(type.isEmpty ? '' : type[0].toUpperCase(), p['osm_id']),
          area: all.skip(own.isNotEmpty ? 1 : 2).join(', '),
          source: 'openstreetmap',
        ),
      );
    }
    return out;
  }

  static String _where(List<String> l, String name) => {
    for (final x in l)
      if (x.isNotEmpty && x != name) x,
  }.join(', ');

  static String _kind(String key, String value) => switch ((key, value)) {
    ('highway', 'bus_stop') => 'bus_stop',
    ('highway', _) => 'street',
    ('place', 'house') || ('building', _) => 'house',
    ('place', 'neighbourhood' || 'quarter' || 'district' || 'borough' || 'locality') => 'suburb',
    ('place', 'hamlet') => 'village',
    ('boundary', _) => 'place',
    _ => Kinds.ofOsm(value)?.id ?? (key == 'shop' ? 'shop' : 'place'),
  };

  /// The number that the map and the index use: the id of OpenStreetMap with its type above bit 44.
  static int? _id(String type, Object? id) {
    final t = const {'N': 1, 'W': 2, 'R': 3}[type];
    return t == null || id is! int ? null : (t << 44) | id;
  }
}
