import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/layers/layer.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';

/// One hour of the sea.
class SeaHour {
  const SeaHour(this.when, {this.wave, this.from, this.period, this.heat, this.level});
  final int when;

  /// Metres, degrees, seconds, degrees of heat, metres over the middle of the sea.
  final double? wave, from, period, heat, level;
}

List<SeaHour> readSea(Object? json) {
  final h = json is Map ? json['hourly'] : null;
  if (h is! Map || h['time'] is! List) return const [];
  double? n(String k, int i) {
    final l = h[k];
    return l is List && i < l.length && l[i] is num ? (l[i] as num).toDouble() : null;
  }

  return [
    for (final (i, t) in (h['time'] as List).indexed)
      if (t is num)
        SeaHour(
          t.toInt(),
          wave: n('wave_height', i),
          from: n('wave_direction', i),
          period: n('wave_period', i),
          heat: n('sea_surface_temperature', i),
          level: n('sea_level_height_msl', i),
        ),
  ];
}

/// The turns of the water: when it is highest and lowest, between two hours too.
List<({int when, double level, bool high})> tidesOf(List<SeaHour> l) {
  final out = <({int when, double level, bool high})>[];
  for (var i = 1; i < l.length - 1; i++) {
    final a = l[i - 1].level, b = l[i].level, c = l[i + 1].level;
    if (a == null || b == null || c == null) continue;
    final high = b >= a && b > c, low = b <= a && b < c;
    if (!high && !low) continue;
    // A curve through the three says where between them it turns.
    final bend = a - 2 * b + c, off = bend == 0 ? 0.0 : (a - c) / (2 * bend);
    out.add((when: l[i].when + (off * 3600).round(), level: b - (a - c) * off / 4, high: high));
  }
  return out;
}

final seaProvider = FutureProvider.autoDispose.family<List<SeaHour>, Point>((ref, at) async {
  final (lon, lat) = rounded(at.$1, at.$2);
  final a = await ref
      .read(clientProvider)
      .get(
        Uri.https('marine-api.open-meteo.com', '/v1/marine', {
          'latitude': '$lat',
          'longitude': '$lon',
          'hourly': 'wave_height,wave_direction,wave_period,sea_surface_temperature,sea_level_height_msl',
          'timeformat': 'unixtime',
          'forecast_days': '4',
          'cell_selection': 'sea',
        }),
        why: Why.weather,
        keep: const Duration(hours: 2),
      );
  if (a.status != 200) throw AppFailure('sea', w('The sea cannot be asked for now. Try again later.'));
  return readSea(a.json);
}, retry: (_, _) => null);

/// Waves, tides and how warm the water is, off the nearest shore of the point.
class SeaPage extends ConsumerWidget {
  const SeaPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final at = ref.watch(meProvider.select((m) => m.at)) ?? ref.read(mapProvider).middle;
    final asked = ref.watch(seaProvider(rounded(at.$1, at.$2))), l = asked.value ?? const <SeaHour>[];
    final now = l.where((h) => h.when <= Clock.unix && h.when > Clock.unix - 3600).firstOrNull;
    final z = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix).offset;
    final tides = [
      for (final t in tidesOf(l))
        if (t.when > Clock.unix - 1800) t,
    ];
    final none = asked.hasValue && !l.any((h) => h.wave != null);
    String metres(double m) => w('{n} m', {'n': a.number(m, 1)});
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Sea: tides and waves')),
          if (now?.wave case final double h)
            Text(
              [
                w('Waves of {n}', {'n': metres(h)}),
                if (now!.from != null) w('from the {wind}', {'wind': wind(now.from!)}),
                if (now.period != null) w('every {n} seconds', {'n': now.period!.round()}),
              ].join(', '),
              style: YfType.strong.copyWith(color: p.ink),
            ),
          if (now?.heat case final double t)
            Text(w('The water has {t}', {'t': a.heat(t)}), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        if (asked.isLoading && l.isEmpty)
          const RowsComing(rows: 4)
        else if (asked.hasError)
          CalmCard(
            AppFailure.of(asked.error!).say,
            icon: Ph.waves,
            action: w('Try again'),
            onAction: () => ref.invalidate(seaProvider),
          )
        else if (none)
          CalmCard(w('No sea near here.'), icon: Ph.waves, detail: w('Stand at a coast, or move the map to one.'))
        else ...[
          if (tides.isNotEmpty)
            YfCard.rows([
              for (final t in tides.take(8))
                YfRow(
                  icon: t.high ? Ph.arrowUp : Ph.arrowDown,
                  title: '${a.hour(t.when, zone: z)}  ${t.high ? w('High water') : w('Low water')}',
                  detail: '${a.day(t.when, zone: z)}, ${metres(t.level)}',
                  trailing: const SizedBox.shrink(),
                ),
            ]),
          YfCard.rows([
            for (final h in l.where((h) => h.when > Clock.unix && h.when % 10800 == 0 && h.wave != null).take(8))
              YfRow(
                icon: Ph.waves,
                title: w('Waves of {n}', {'n': metres(h.wave!)}),
                detail: '${a.day(h.when, zone: z)} ${a.hour(h.when, zone: z)}',
                trailing: const SizedBox.shrink(),
              ),
          ]),
        ],
        _SeaMarks(),
        Text(
          w('A forecast by Open-Meteo for the open sea, not for steering a boat. Harbours have their own tables.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

class _SeaMarks extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layer = MapLayers.all.value.where((l) => l.id == 'sea').firstOrNull;
    if (layer == null) return const SizedBox.shrink();
    return YfCard.rows([
      YfSwitchRow(
        icon: layer.icon,
        title: w(layer.title),
        detail: layer.detail.isEmpty ? null : w(layer.detail),
        value: ref.watch(setting(layersOn)).contains('sea'),
        onChanged: (x) => ref.read(layersProvider.notifier).put(layer, x),
      ),
    ]);
  }
}
