import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/keys.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import 'area_online.dart';

/// The plugs that yfgo knows, with the names people use.
const plugNames = {
  'type2': 'Type 2',
  'ccs': 'CCS',
  'chademo': 'CHAdeMO',
  'type1': 'Type 1',
  'tesla': 'Tesla',
  'bharat': 'Bharat DC',
};

/// A place to charge. What is not known is empty, and is said so.
class Charger {
  const Charger({
    required this.spot,
    this.plugs = const [],
    this.kw,
    this.price = '',
    this.by = '',
    this.works,
    this.from = '',
  });
  final Spot spot;
  final List<String> plugs;
  final double? kw;

  /// As it is written there: `0.45 EUR/kWh`.
  final String price;

  /// Who runs it.
  final String by;

  /// Null when nobody said.
  final bool? works;

  /// Empty for the saved map.
  final String from;

  /// What is counted with when the power is not known: what such a plug gives at the least.
  double get power => kw ?? (plugs.contains('ccs') || plugs.contains('chademo') || plugs.contains('tesla') ? 50 : 7);

  /// The price of a kWh, when the words have one.
  double? get perKwh {
    final m = RegExp(r'(\d+(?:[.,]\d+)?)\s*[^\d/]*/\s*k\s*wh', caseSensitive: false).firstMatch(price);
    return m == null ? null : double.tryParse(m[1]!.replaceAll(',', '.'));
  }

  bool fits(List<String> mine) => mine.isEmpty || plugs.isEmpty || plugs.any(mine.contains);

  YfCharger get core => YfCharger(lon: spot.at.$1, lat: spot.at.$2, kw: power, plugs: plugs, price: perKwh);

  /// From the facts of OpenStreetMap.
  factory Charger.of(YfPlace p) {
    final f = {for (final (k, v) in p.more) k: v};
    bool has(String k) => f[k] != null && f[k] != 'no' && f[k] != '0';
    final kw = RegExp(r'\d+(?:[.,]\d+)?').allMatches(f['charging_station:output'] ?? '').map((m) {
      final v = double.parse(m[0]!.replaceAll(',', '.'));
      return v > 1000 ? v / 1000 : v; // some write watts
    }).toList()..sort();
    return Charger(
      spot: Spot.of(p),
      plugs: [
        if (has('socket:type2') || has('socket:type2_cable')) 'type2',
        if (has('socket:ccs') || has('socket:type2_combo')) 'ccs',
        if (has('socket:chademo')) 'chademo',
        if (has('socket:type1')) 'type1',
        if (has('socket:tesla_supercharger') || has('socket:tesla_destination') || has('socket:nacs')) 'tesla',
        if (has('socket:gb_dc') || has('socket:bharat_dc')) 'bharat',
      ],
      kw: kw.lastOrNull,
      price: f['charge'] ?? (f['fee'] == 'no' ? w('free') : ''),
      by: f['operator'] ?? f['network'] ?? p.brand,
    );
  }
}

final chargersProvider = Provider<Chargers>(Chargers.new);

class Chargers {
  Chargers(this.ref);
  final Ref ref;

  static const chargeMap = 'Open Charge Map';

  /// The nearest ones: from the saved map, and from Open Charge Map when the person has a key.
  Future<List<Charger>> near(Point at, {double within = 10000, int most = 40, bool whole = true}) async {
    final index = await ref.read(areaOnlineProvider).best(at, whole: whole);
    final own = [
      for (final n
          in await index?.near(
                lon: at.$1,
                lat: at.$2,
                only: const YfFilter(flags: [], open: false, kinds: ['charging']),
                within: within,
                most: most,
                when: Clock.unix,
              ) ??
              const <YfNear>[])
        Charger.of(n.place),
    ];
    final s = ref.read(settingsProvider.notifier), key = s.get(chargeMapKey);
    if (key.isEmpty || s.get(onlyOffline)) return own;
    try {
      final a = await ref
          .read(clientProvider)
          .get(nearUri(at, within, most, key), why: Why.fuel, keep: const Duration(days: 1));
      if (a.status == 401 || a.status == 403) {
        throw AppFailure('key', w('Open Charge Map does not take this key.'));
      }
      if (a.status == 200) return joined(own, read(a.json), at).take(most).toList();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.code == 'key') rethrow;
      Log.say('chargers', e.code); // the saved map is still good
    }
    return own;
  }

  /// Around a whole way: asked at points of it.
  Future<List<Charger>> along(List<Point> line, {double within = 3000}) async {
    final out = <String, Charger>{};
    var gone = double.infinity;
    for (var i = 0; i < line.length; i++) {
      if (i > 0) gone += metresBetween(line[i - 1], line[i]);
      if (gone < within * 1.4 && i < line.length - 1) continue;
      gone = 0;
      for (final c in await near(line[i], within: within, most: 30)) {
        out['${(c.spot.at.$1 * 1e4).round()} ${(c.spot.at.$2 * 1e4).round()}'] = c;
      }
      if (out.length > 400) break;
    }
    return out.values.toList();
  }

  /// The same charger from both is one: 60 m is the same car park. The list of the net knows more about it.
  static List<Charger> joined(List<Charger> own, List<Charger> far, Point at) {
    final out = [
      ...far,
      for (final o in own)
        if (!far.any((f) => metresBetween(f.spot.at, o.spot.at) < 60)) o,
    ];
    return out..sort((a, b) => metresBetween(at, a.spot.at).compareTo(metresBetween(at, b.spot.at)));
  }

  /// https://openchargemap.org/site/develop/api. The place is rounded to 100 m.
  static Uri nearUri(Point at, double within, int most, String key) => Uri.https('api.openchargemap.io', '/v3/poi', {
    'output': 'json',
    'latitude': at.$2.toStringAsFixed(3),
    'longitude': at.$1.toStringAsFixed(3),
    'distance': '${(within / 1000).ceil()}',
    'distanceunit': 'KM',
    'maxresults': '$most',
    'compact': 'false',
    'verbose': 'false',
    'key': key,
  });

  static String? _plug(int? id) => switch (id) {
    1 => 'type1',
    2 => 'chademo',
    25 || 1036 => 'type2',
    32 || 33 => 'ccs',
    8 || 27 || 30 || 1031 => 'tesla',
    _ => null,
  };

  static List<Charger> read(Object? json) => [
    for (final p in (json! as List).cast<Map>())
      if (p['AddressInfo'] case final Map a when a['Latitude'] is num && a['Longitude'] is num)
        () {
          final all = ((p['Connections'] as List?) ?? const []).cast<Map>();
          final kw = [
            for (final c in all)
              if (c['PowerKW'] case final num v) v.toDouble(),
          ]..sort();
          return Charger(
            spot: Spot(
              at: ((a['Longitude'] as num).toDouble(), (a['Latitude'] as num).toDouble()),
              name: a['Title'] as String? ?? '',
              kind: 'charging',
              source: 'net',
            ),
            plugs: {for (final c in all) ?_plug(c['ConnectionTypeID'] as int?)}.toList(),
            kw: kw.lastOrNull,
            price: p['UsageCost'] as String? ?? '',
            by: (p['OperatorInfo'] as Map?)?['Title'] as String? ?? '',
            works: (p['StatusType'] as Map?)?['IsOperational'] as bool?,
            from: chargeMap,
          );
        }(),
  ];
}
