import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import 'area_online.dart';
import 'regions.dart';

/// A station of shared bikes, or one bike that stands free. A number that is null is one that nobody tells.
class SharedBike {
  const SharedBike({
    required this.at,
    required this.name,
    this.bikes,
    this.docks,
    this.rents = true,
    this.takes = true,
    this.single = false,
    this.scooter = false,
    this.by = '',
    this.when = 0,
    this.link = '',
  });
  final Point at;
  final String name;
  final int? bikes, docks;

  /// Whether one gets a bike there now, and whether one may bring it back.
  final bool rents, takes;
  final bool single, scooter;

  /// The system: `Vélib`.
  final String by;

  /// When it was counted, Unix seconds, 0 when that is not told.
  final int when;

  /// Opens the app of the system.
  final String link;
}

final sharedBikesProvider = Provider<SharedBikes>(SharedBikes.new);

/// Free bikes and docks. Transitous joins the open lists of many cities. Where it knows none, the list of the city itself is
/// asked, from the catalogue of MobilityData.
class SharedBikes {
  SharedBikes(this.ref);
  final Ref ref;

  Future<List<SharedBike>> near(Point at, {double within = 1500}) async {
    AppFailure? why;
    try {
      final a = await ref
          .read(clientProvider)
          .get(rentalsUri(at, within), why: Why.transit, keep: const Duration(seconds: 60));
      if (a.status == 200) {
        final l = readRentals(a.json, a.from ?? Clock.unix);
        if (l.isNotEmpty) return sorted(l, at, within);
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e is OnlyOffline) rethrow;
      why = e;
    }
    try {
      return sorted(await _city(at), at, within);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      throw why ?? e;
    }
  }

  static List<SharedBike> sorted(List<SharedBike> l, Point at, double within) => [
    for (final x in l)
      if (metresBetween(at, x.at) <= within) x,
  ]..sort((a, b) => metresBetween(at, a.at).compareTo(metresBetween(at, b.at)));

  /// https://redocly.github.io/redoc/?url=https://raw.githubusercontent.com/motis-project/motis/master/openapi.yaml, `/api/v1/rentals`.
  static Uri rentalsUri(Point at, double within) {
    final a = goFrom(goFrom(at, 0, within), 90, within), b = goFrom(goFrom(at, 180, within), 270, within);
    String p(Point x) => '${x.$2.toStringAsFixed(3)},${x.$1.toStringAsFixed(3)}';
    return Uri.https('api.transitous.org', '/api/v1/rentals', {
      'max': p(a),
      'min': p(b),
      'withStations': 'true',
      'withVehicles': 'true',
      'withProviders': 'true',
      'withZones': 'false',
    });
  }

  static bool _bike(Object? form) => const {'BICYCLE', 'CARGO_BICYCLE', 'bicycle', 'cargo_bicycle'}.contains(form);

  static List<SharedBike> readRentals(Object? json, int when) {
    if (json is! Map) return const [];
    final names = {
      for (final p in json['providers'] as List? ?? const [])
        if (p is Map) '${p['id']}': '${p['name'] ?? ''}',
    };
    String by(Map x) => names['${x['providerId']}'] ?? '${x['providerId'] ?? ''}';
    return [
      for (final x in json['stations'] as List? ?? const [])
        if (x is Map && ((x['formFactors'] as List? ?? const []).isEmpty || (x['formFactors'] as List).any(_bike)))
          SharedBike(
            at: ((x['lon'] as num).toDouble(), (x['lat'] as num).toDouble()),
            name: '${x['name'] ?? ''}',
            bikes: (x['numVehiclesAvailable'] as num?)?.toInt(),
            docks: _sum(x['vehicleDocksAvailable']),
            rents: x['isRenting'] != false,
            takes: x['isReturning'] != false,
            by: by(x),
            when: when,
            link: '${x['rentalUriWeb'] ?? ''}',
          ),
      for (final x in json['vehicles'] as List? ?? const [])
        if (x is Map && x['isReserved'] != true && x['isDisabled'] != true && '${x['stationId'] ?? ''}'.isEmpty)
          SharedBike(
            at: ((x['lon'] as num).toDouble(), (x['lat'] as num).toDouble()),
            name: '',
            bikes: 1,
            single: true,
            scooter: !_bike(x['formFactor']),
            by: by(x),
            when: when,
            link: '${x['rentalUriWeb'] ?? ''}',
          ),
    ];
  }

  static int? _sum(Object? m) =>
      m is Map && m.isNotEmpty ? m.values.whereType<num>().fold<int>(0, (a, b) => a + b.toInt()) : null;

  // The list of a city.

  static final catalogue = Uri.parse('https://raw.githubusercontent.com/MobilityData/gbfs/master/systems.csv');

  Future<List<SharedBike>> _city(Point at) async {
    final client = ref.read(clientProvider), country = ref.read(settingsProvider.notifier).get(countrySetting);
    final index = await ref.read(areaOnlineProvider).best(at);
    final towns = {
      for (final n
          in await index?.near(
                lon: at.$1,
                lat: at.$2,
                only: const YfFilter(flags: [], open: false, kinds: ['city', 'town']),
                within: 30000,
                most: 30,
                when: Clock.unix,
              ) ??
              const <YfNear>[]) ...[n.place.name, for (final (_, x) in n.place.names) x],
    };
    if (country.isEmpty || towns.isEmpty) return const [];
    final c = await client.get(catalogue, why: Why.transit, keep: const Duration(days: 30));
    final out = <SharedBike>[];
    for (final (name, address) in systemsOf(c.text, country, towns).take(3)) {
      try {
        out.addAll(await _system(client, name, address));
      } on Object catch (x) {
        final e = AppFailure.of(x);
        Log.say('bikes', e.code);
      }
    }
    return out;
  }

  /// The systems of a country whose place is one of these towns: name and the address of its list.
  static List<(String, Uri)> systemsOf(String csv, String country, Set<String> towns) {
    final rows = readCsv(csv);
    if (rows.isEmpty) return const [];
    final head = [for (final h in rows.first) h.toLowerCase()];
    int at(String part) => head.indexWhere((h) => h.contains(part));
    final cc = at('country'), n = at('name'), place = at('location'), url = at('auto-discovery');
    if ([cc, n, place, url].any((x) => x < 0)) return const [];
    final own = {for (final t in towns) t.toLowerCase()};
    return [
      for (final r in rows.skip(1))
        if (r.length > url && r[cc] == country && Uri.tryParse(r[url])?.host.isNotEmpty == true)
          if (Uri.parse(r[url]).isScheme('https') &&
              r[place].toLowerCase().split(RegExp(r'[,/&()]| - ')).any((x) => own.contains(x.trim())))
            (r[n], Uri.parse(r[url])),
    ];
  }

  /// Values with commas stand between quotes.
  static List<List<String>> readCsv(String s) {
    final out = <List<String>>[];
    var row = <String>[];
    final b = StringBuffer();
    var quoted = false;
    void cell() {
      row.add(b.toString().trim());
      b.clear();
    }

    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (quoted) {
        if (c != '"') {
          b.write(c);
        } else if (i + 1 < s.length && s[i + 1] == '"') {
          b.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == ',') {
        cell();
      } else if (c == '\n') {
        cell();
        out.add(row);
        row = [];
      } else if (c != '\r') {
        b.write(c);
      }
    }
    if (b.isNotEmpty || row.isNotEmpty) {
      cell();
      out.add(row);
    }
    return out;
  }

  /// https://gbfs.org/specification/reference/, versions 1 to 3.
  static Future<List<SharedBike>> _system(YfClient client, String name, Uri address) async {
    Future<Object?> get(Uri u, Duration keep) async => (await client.get(u, why: Why.transit, keep: keep)).json;
    final f = feedsOf(await get(address, const Duration(days: 1)));
    const now = Duration(seconds: 60);
    final info = f['station_information'], status = f['station_status'];
    final free = f['vehicle_status'] ?? f['free_bike_status'];
    return [
      if (info != null && status != null)
        ...readStations(name, await get(info, const Duration(days: 1)), await get(status, now)),
      if (free != null) ...readFree(name, await get(free, now)),
    ];
  }

  static Map<String, Uri> feedsOf(Object? json) {
    final d = json is Map ? json['data'] : null;
    if (d is! Map) return const {};
    // Before version 3 there was one list for each language.
    final feeds =
        d['feeds'] ?? ((d[Words.language] ?? d['en'] ?? d.values.firstOrNull) as Map?)?['feeds'] ?? const <Object>[];
    return {
      for (final x in feeds as List)
        if (x is Map && Uri.tryParse('${x['url']}') != null) '${x['name']}': Uri.parse('${x['url']}'),
    };
  }

  static String _name(Object? x) => switch (x) {
    final String s => s,
    final List l when l.isNotEmpty =>
      '${((l.where((e) => (e as Map)['language'] == Words.language).firstOrNull ?? l.first) as Map)['text']}',
    _ => '',
  };

  static int _when(Object? x) => x is num ? x.toInt() : (DateTime.tryParse('$x')?.millisecondsSinceEpoch ?? 0) ~/ 1000;

  static List<SharedBike> readStations(String by, Object? info, Object? status) {
    List list(Object? j) => ((j as Map?)?['data'] as Map?)?['stations'] as List? ?? const [];
    final now = {
      for (final s in list(status))
        if (s is Map) '${s['station_id']}': s,
    };
    bool yes(Object? v) => v != false && v != 0;
    return [
      for (final s in list(info))
        if (s is Map && s['lat'] is num && s['lon'] is num)
          () {
            final n = now['${s['station_id']}'] ?? const {};
            return SharedBike(
              at: ((s['lon'] as num).toDouble(), (s['lat'] as num).toDouble()),
              name: _name(s['name']),
              bikes: ((n['num_vehicles_available'] ?? n['num_bikes_available']) as num?)?.toInt(),
              docks: (n['num_docks_available'] as num?)?.toInt(),
              rents: yes(n['is_renting']) && yes(n['is_installed']),
              takes: yes(n['is_returning']) && yes(n['is_installed']),
              by: by,
              when: _when(n['last_reported']),
            );
          }(),
    ];
  }

  static List<SharedBike> readFree(String by, Object? json) {
    final d = (json as Map?)?['data'] as Map?;
    return [
      for (final b in (d?['vehicles'] ?? d?['bikes']) as List? ?? const [])
        if (b is Map && b['lat'] is num && b['lon'] is num && _off(b['is_reserved']) && _off(b['is_disabled']))
          if (b['station_id'] == null)
            SharedBike(
              at: ((b['lon'] as num).toDouble(), (b['lat'] as num).toDouble()),
              name: '',
              bikes: 1,
              single: true,
              by: by,
              when: _when(b['last_reported']),
            ),
    ];
  }

  static bool _off(Object? v) => v != true && v != 1;
}
