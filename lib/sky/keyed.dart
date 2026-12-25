import 'package:flutter/widgets.dart' show IconData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/keys.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../map/layers/layer.dart';

/// Layers that are there as soon as the person has a free key for them.
void watchKeyedLayers(WidgetRef ref) {
  String key(Ref ref, Setting<String> s) => ref.read(settingsProvider.notifier).get(s);
  MapLayer weather(String id, String of, String title, IconData icon, String words, int order) => MapLayer(
    id: id,
    title: title,
    detail: 'All over the world, also where no radar is',
    icon: icon,
    words: words,
    order: order,
    online: true,
    credit: 'OpenWeather',
    // Their pictures are coarse: deeper ones would be more questions and no more to see.
    sources: {id: pictures(id, deepest: 6)},
    layers: (_) => [
      {
        'id': id,
        'type': 'raster',
        'source': id,
        'below': 'road-names',
        'paint': {'raster-opacity': 0.75},
      },
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      id,
      (z, x, y) => Uri.https('tile.openweathermap.org', '/map/$of/$z/$x/$y.png', {'appid': key(ref, openWeatherKey)}),
      keep: const Duration(minutes: 20),
    ),
  );

  void match(String k, List<MapLayer> own) {
    final ids = {for (final l in own) l.id};
    if (k.isNotEmpty) return MapLayers.add(own);
    if (MapLayers.all.value.any((l) => ids.contains(l.id))) {
      MapLayers.all.value = [
        for (final l in MapLayers.all.value)
          if (!ids.contains(l.id)) l,
      ];
    }
  }

  final skies = [
    weather('owm-rain', 'precipitation_new', 'Rain and snow now', Ph.cloudRain, 'rain snow precipitation monsoon', 31),
    weather('owm-clouds', 'clouds_new', 'Clouds now', Ph.cloud, 'clouds sky cover', 32),
    weather('owm-wind', 'wind_new', 'Wind now', Ph.wind, 'wind storm cyclone', 33),
    weather('owm-heat', 'temp_new', 'Temperature now', Ph.thermometer, 'heat cold temperature', 34),
  ];
  final stations = MapLayer(
    id: 'stations',
    title: 'Air, measured at stations',
    detail: 'The number is the index of the USA: under 50 is good, over 150 is bad',
    icon: Ph.gauge,
    words: 'aqi air quality smog pollution station pm2.5 measured',
    order: 36,
    online: true,
    credit: 'World Air Quality Index Project',
    sources: {'stations': pictures('stations')},
    layers: (_) => [
      {'id': 'stations', 'type': 'raster', 'source': 'stations'},
    ],
    start: (ref, _) => giveFrom(
      ref.read(clientProvider),
      'stations',
      (z, x, y) => Uri.https('tiles.waqi.info', '/tiles/usepa-aqi/$z/$x/$y.png', {'token': key(ref, stationsKey)}),
      keep: const Duration(minutes: 15),
    ),
  );
  ref
    ..listenManual(setting(openWeatherKey), (_, k) => match(k, skies), fireImmediately: true)
    ..listenManual(setting(stationsKey), (_, k) => match(k, [stations]), fireImmediately: true);
}

/// What the nearest station of the World Air Quality Index Project measures.
class AirStation {
  const AirStation(this.name, this.index, this.at, this.by, {this.page = ''});
  final String name;

  /// The index of the USA, 0 to 500.
  final int index;
  final Point at;

  /// Who measures. They want to be named.
  final List<String> by;
  final String page;

  static AirStation? read(Object? json) {
    if (json is! Map || json['status'] != 'ok' || json['data'] is! Map) return null;
    final d = json['data'] as Map, city = d['city'], n = num.tryParse('${d['aqi']}');
    if (n == null || city is! Map) return null;
    final geo = city['geo'];
    if (geo is! List || geo.length < 2 || geo[0] is! num || geo[1] is! num) return null;
    return AirStation(
      '${city['name'] ?? ''}',
      n.round(),
      ((geo[1] as num).toDouble(), (geo[0] as num).toDouble()),
      [
        for (final a in (d['attributions'] as List?) ?? const [])
          if (a is Map && '${a['name'] ?? ''}'.isNotEmpty) '${a['name']}',
      ],
      page: '${city['url'] ?? ''}',
    );
  }
}

/// Null without a key, and when the nearest station is too far away to say anything (40 km). The place is rounded to 1 km.
final stationProvider = FutureProvider.autoDispose.family<AirStation?, Point>((ref, near) async {
  final key = ref.watch(setting(stationsKey));
  if (key.isEmpty) return null;
  final lat = near.$2.toStringAsFixed(2), lon = near.$1.toStringAsFixed(2);
  final a = await ref
      .read(clientProvider)
      .get(Uri.https('api.waqi.info', '/feed/geo:$lat;$lon/', {'token': key}), why: Why.weather);
  if (a.status != 200) return null;
  final s = AirStation.read(a.json);
  return s == null || metresBetween(near, s.at) > 40000 ? null : s;
}, retry: (_, _) => null);

/// A camera that looks at a place, from Windy.
class SkyCamera {
  const SkyCamera(this.title, this.at, this.picture, this.page, {this.when = 0, this.city = ''});
  final String title, picture, page, city;
  final Point at;

  /// Unix seconds of the picture.
  final int when;

  static List<SkyCamera> read(Object? json) => [
    for (final c in ((json as Map?)?['webcams'] as List?) ?? const [])
      if (c is Map && c['status'] == 'active' && c['location'] is Map && c['images'] is Map)
        if (((c['images'] as Map)['current'] as Map?)?['preview'] case final String picture)
          if ((c['location'] as Map)['latitude'] is num && (c['location'] as Map)['longitude'] is num)
            SkyCamera(
              '${c['title'] ?? ''}',
              (
                ((c['location'] as Map)['longitude'] as num).toDouble(),
                ((c['location'] as Map)['latitude'] as num).toDouble(),
              ),
              picture,
              '${(c['urls'] as Map?)?['detail'] ?? 'https://www.windy.com/webcams/${c['webcamId']}'}',
              when: (DateTime.tryParse('${c['lastUpdatedOn']}')?.millisecondsSinceEpoch ?? 0) ~/ 1000,
              city: '${(c['location'] as Map)['city'] ?? ''}',
            ),
  ];
}

/// Cameras within 50 km, the nearest first. Their pictures live for ten minutes only, so nothing is kept.
final camerasProvider = FutureProvider.autoDispose.family<List<SkyCamera>, Point>((ref, at) async {
  final key = ref.watch(setting(camerasKey));
  if (key.isEmpty) return const [];
  final a = await ref
      .read(clientProvider)
      .get(
        Uri.https('api.windy.com', '/webcams/api/v3/webcams', {
          'nearby': '${at.$2.toStringAsFixed(2)},${at.$1.toStringAsFixed(2)},50',
          'include': 'images,location,urls',
          'limit': '30',
        }),
        why: Why.sky,
        headers: {'x-windy-api-key': key},
      );
  if (a.status == 401 || a.status == 403) throw AppFailure('key', 'Windy does not know this key.');
  if (a.status != 200) throw AppFailure('cameras', 'The cameras cannot be reached now.');
  return SkyCamera.read(a.json)..sort((x, y) => metresBetween(at, x.at).compareTo(metresBetween(at, y.at)));
}, retry: (_, _) => null);
