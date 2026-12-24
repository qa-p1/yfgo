import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/keys.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';

/// A fuel station with its public prices for a litre (a kilogram of gas), in euro.
class FuelStop {
  const FuelStop({required this.spot, required this.prices, this.open, this.when = ''});
  final Spot spot;
  final Map<YfFuel, double> prices;
  final bool? open;

  /// When the station told it, as the list says it.
  final String when;
}

/// The countries with an open list that yfgo reads, and who runs it. One line each, so another is quickly added.
const fuelLists = {
  'AT': 'E-Control',
  'DE': 'Tankerkönig, MTS-K',
  'ES': 'Geoportal Gasolineras',
  'FR': 'prix-carburants.gouv.fr',
  'IT': 'MIMIT',
};
bool hasFuelList(String country) => fuelLists.containsKey(country);

final fuelFinder = Provider<FuelFinder>(FuelFinder.new);

class FuelFinder {
  FuelFinder(this.ref);
  final Ref ref;

  /// Stations around some points, each once. Throws `no-list` where the country has none, `key` where one is needed.
  Future<List<FuelStop>> around(String country, List<Point> at, {double within = 8000}) async {
    if (!hasFuelList(country)) {
      throw AppFailure('no-list', w('This country has no open list of prices that yfgo can read.'));
    }
    final key = ref.read(settingsProvider.notifier).get(tankerKey);
    if (country == 'DE' && key.isEmpty) {
      throw AppFailure('key', w('The German list wants a free key of your own.'));
    }
    final out = <String, FuelStop>{};
    for (final p in at) {
      final a = await ref
          .read(clientProvider)
          .get(
            _uri(country, p, within, key),
            why: Why.fuel,
            keep: Duration(minutes: country == 'IT' || country == 'ES' ? 240 : 10),
            limit: const Duration(seconds: 60),
          );
      if (a.status != 200) throw AppFailure('net', w('The list of prices does not answer now.'));
      String? places;
      if (country == 'IT') {
        final b = await ref
            .read(clientProvider)
            .get(
              Uri.https('www.mimit.gov.it', '/images/exportCSV/anagrafica_impianti_attivi.csv'),
              why: Why.fuel,
              keep: const Duration(days: 3),
              limit: const Duration(seconds: 60),
            );
        places = b.text;
      }
      final text = a.text;
      // The lists of whole countries have some megabytes, so they are read beside the screen.
      final l = await Isolate.run(() => readFuel(country, text, p, within, places: places));
      for (final s in l) {
        out['${s.spot.at}'] = s;
      }
    }
    return out.values.toList();
  }

  /// Only the place to 1 km leaves the device.
  static Uri _uri(String country, Point p, double within, String key) {
    final lat = p.$2.toStringAsFixed(2), lon = p.$1.toStringAsFixed(2), km = (within / 1000).ceil();
    return switch (country) {
      'AT' => Uri.https('api.e-control.at', '/sprit/1.0/search/gas-stations/by-address', {
        'latitude': lat,
        'longitude': lon,
        'fuelType': 'SUP',
        'includeClosed': 'true',
      }),
      'DE' => Uri.https('creativecommons.tankerkoenig.de', '/json/list.php', {
        'lat': lat,
        'lng': lon,
        'rad': '$km',
        'type': 'all',
        'sort': 'dist',
        'apikey': key,
      }),
      'ES' => Uri.https(
        'sedeaplicaciones.minetur.gob.es',
        '/ServiciosRESTCarburantes/PreciosCarburantes/EstacionesTerrestres/',
      ),
      'FR' => Uri.https(
        'data.economie.gouv.fr',
        '/api/explore/v2.1/catalog/datasets/prix-des-carburants-en-france-flux-instantane-v2/records',
        {'where': "within_distance(geom, geom'POINT($lon $lat)', ${km}km)", 'limit': '100'},
      ),
      _ => Uri.https('www.mimit.gov.it', '/images/exportCSV/prezzo_alle_8.csv'),
    };
  }
}

double? _d(Object? v) => switch (v) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s.trim().replaceAll(',', '.')),
  _ => null,
};

/// Reads the list of a country. What is broken in it is left out.
List<FuelStop> readFuel(String country, String text, Point near, double within, {String? places}) {
  FuelStop? stop(
    double? lon,
    double? lat,
    String name,
    String street,
    Map<YfFuel, double?> p, {
    bool? open,
    String when = '',
  }) {
    if (lon == null || lat == null || metresBetween(near, (lon, lat)) > within) return null;
    final prices = {
      for (final e in p.entries)
        if (e.value != null && e.value! > 0.2 && e.value! < 10) e.key: e.value!,
    };
    if (prices.isEmpty) return null;
    return FuelStop(
      spot: Spot(at: (lon, lat), name: name.trim(), kind: 'fuel', street: street.trim(), source: 'net'),
      prices: prices,
      open: open,
      when: when,
    );
  }

  if (country == 'IT') return _italy(text, places ?? '', stop);
  final json = jsonDecode(text);
  switch (country) {
    case 'AT':
      return [
        for (final s in (json as List).cast<Map>())
          if (s['location'] case final Map l)
            ?stop(_d(l['longitude']), _d(l['latitude']), s['name'] as String? ?? '', l['address'] as String? ?? '', {
              for (final p in (s['prices'] as List? ?? const []).cast<Map>())
                ?switch (p['fuelType']) {
                  'SUP' => YfFuel.petrol,
                  'DIE' => YfFuel.diesel,
                  'GAS' => YfFuel.gas,
                  _ => null,
                }: _d(
                  p['amount'],
                ),
            }, open: s['open'] as bool?),
      ];
    case 'DE':
      return [
        for (final s in ((json as Map)['stations'] as List? ?? const []).cast<Map>())
          ?stop(
            _d(s['lng']),
            _d(s['lat']),
            (s['brand'] as String? ?? '').isEmpty ? s['name'] as String? ?? '' : s['brand'] as String,
            '${s['street'] ?? ''} ${s['houseNumber'] ?? ''}',
            {YfFuel.petrol: _d(s['e5']) ?? _d(s['e10']), YfFuel.diesel: _d(s['diesel'])},
            open: s['isOpen'] as bool?,
          ),
      ];
    case 'FR':
      return [
        for (final s in ((json as Map)['results'] as List? ?? const []).cast<Map>())
          if (s['geom'] case final Map g)
            ?stop(_d(g['lon']), _d(g['lat']), '', '${s['adresse'] ?? ''}, ${s['ville'] ?? ''}', {
              YfFuel.petrol: _d(s['sp95_prix']) ?? _d(s['e10_prix']) ?? _d(s['sp98_prix']),
              YfFuel.diesel: _d(s['gazole_prix']),
              YfFuel.gas: _d(s['gplc_prix']),
            }, when: '${s['gazole_maj'] ?? s['e10_maj'] ?? ''}'),
      ];
    case 'ES':
      final when = '${(json as Map)['Fecha'] ?? ''}';
      return [
        for (final s in (json['ListaEESSPrecio'] as List? ?? const []).cast<Map>())
          ?stop(
            _d(s['Longitud (WGS84)']),
            _d(s['Latitud']),
            s['Rótulo'] as String? ?? '',
            s['Dirección'] as String? ?? '',
            {
              YfFuel.petrol: _d(s['Precio Gasolina 95 E5']) ?? _d(s['Precio Gasolina 95 E10']),
              YfFuel.diesel: _d(s['Precio Gasoleo A']),
              YfFuel.gas: _d(s['Precio Gases licuados del petróleo']),
            },
            when: when,
          ),
      ];
  }
  return const [];
}

/// Two tables with lines: the stations, and the prices by the number of the station. The sign between was `;` and is `|` now.
List<FuelStop> _italy(
  String prices,
  String places,
  FuelStop? Function(double?, double?, String, String, Map<YfFuel, double?>, {bool? open, String when}) stop,
) {
  List<List<String>> table(String s) {
    final l = const LineSplitter().convert(s).where((x) => x.isNotEmpty).skip(1).toList();
    if (l.isEmpty) return const [];
    final sign = l.first.contains('|') ? '|' : ';';
    return [for (final x in l.skip(1)) x.split(sign)];
  }

  final by = <String, Map<YfFuel, double?>>{}, when = <String, String>{};
  for (final r in table(prices)) {
    if (r.length < 5) continue;
    final f = switch (r[1].trim().toLowerCase()) {
      'benzina' => YfFuel.petrol,
      'gasolio' => YfFuel.diesel,
      'gpl' => YfFuel.gas,
      _ => null,
    };
    final v = _d(r[2]);
    if (f == null || v == null) continue;
    final p = by[r[0]] ??= {};
    // The cheaper one is where you fill yourself.
    if (p[f] == null || v < p[f]!) p[f] = v;
    when[r[0]] = r[4];
  }
  return [
    for (final r in table(places))
      if (r.length >= 10 && by[r[0]] != null)
        ?stop(_d(r[9]), _d(r[8]), r[2], '${r[5]}, ${r[6]}', by[r[0]]!, when: when[r[0]] ?? ''),
  ];
}
