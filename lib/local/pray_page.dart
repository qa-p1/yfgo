import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../world/near_page.dart';

const _showTimes = Setting('pray.times', false);

/// Places to pray around you, the hours of prayer by the sun and the direction to pray.
class PrayPage extends ConsumerWidget {
  const PrayPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider);
    final at = me.at ?? ref.read(mapProvider).middle, on = ref.watch(setting(_showTimes));
    final z = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix);
    final day = (Clock.unix + z.offset) ~/ 86400;
    final way = yfQibla(lon: at.$1, lat: at.$2);
    YfPrayers of(int d) => yfPrayers(
      lon: at.$1,
      lat: at.$2,
      date: d,
      method: yfPrayerMethod(lon: at.$1, lat: at.$2),
    );
    List<(String, int)> list(YfPrayers t) => [
      if (t.fajr != null) (w('Fajr'), t.fajr!),
      if (t.dhuhr != null) (w('Dhuhr'), t.dhuhr!),
      if (t.asr != null) (w('Asr'), t.asr!),
      if (t.maghrib != null) (w('Maghrib'), t.maghrib!),
      if (t.isha != null) (w('Isha'), t.isha!),
    ];
    final today = on ? list(of(day)) : const <(String, int)>[];
    final next = on ? [...today, ...list(of(day + 1))].where((x) => x.$2 > Clock.unix).firstOrNull : null;
    return NearPage(
      title: w('Places to pray'),
      sorts: const [
        NearSort('All', ['temple', 'mosque', 'gurdwara', 'church', 'synagogue', 'worship'], within: 4000),
        NearSort('Temples', ['temple'], within: 8000),
        NearSort('Mosques', ['mosque'], within: 8000),
        NearSort('Gurdwaras', ['gurdwara'], within: 15000),
        NearSort('Churches', ['church'], within: 15000),
        NearSort('Synagogues', ['synagogue'], within: 30000),
      ],
      above: [
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.clock,
            title: w('Hours of prayer and the direction'),
            detail: next == null
                ? w('Counted from the sun, on this device')
                : w('{name} at {t}, in {time}', {
                    'name': next.$1,
                    't': a.hour(next.$2, zone: z.offset),
                    'time': a.time((next.$2 - Clock.unix).toDouble()),
                  }),
            value: on,
            onChanged: (x) => ref.read(settingsProvider.notifier).put(_showTimes, x),
          ),
        ]),
        if (on)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final (name, t) in today)
                  Row(
                    children: [
                      Expanded(
                        child: Text(name, style: YfType.strong.copyWith(color: t == next?.$2 ? p.ink : p.inkSoft)),
                      ),
                      Text(
                        a.hour(t, zone: z.offset),
                        style: YfType.numberSmall.copyWith(color: t == next?.$2 ? p.ink : p.inkSoft, fontSize: 17),
                      ),
                    ],
                  ),
                Row(
                  spacing: 14,
                  children: [
                    Transform.rotate(
                      angle: (way - (me.compass >= 0 ? me.compass : 0)) * 3.14159265 / 180,
                      child: Icon(PhFill.navigationArrow, size: 30, color: p.accent),
                    ),
                    Expanded(
                      child: Text(
                        me.compass >= 0
                            ? w('Turn until the arrow points up: {n}°, {wind}', {'n': way.round(), 'wind': wind(way)})
                            : w('To pray: {n}°, {wind}', {'n': way.round(), 'wind': wind(way)}),
                        style: YfType.body.copyWith(color: p.ink),
                      ),
                    ),
                  ],
                ),
                Text(w('Mosques may keep other minutes. Ask yours.'), style: YfType.caption.copyWith(color: p.inkSoft)),
              ],
            ),
          ),
      ],
    );
  }
}
