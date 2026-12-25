import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/weather.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../world/near_page.dart';

/// Cool places, water and shade for a hot day.
class CoolPage extends ConsumerWidget {
  const CoolPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = ref.watch(meProvider.select((m) => m.at)) ?? ref.read(mapProvider).middle;
    final a = ref.watch(amountsProvider), p = context.yf;
    final f = ref.watch(weatherProvider(weatherAt(at))).value, now = f?.now;
    final hot = (now?.feels ?? now?.heat ?? 0) >= 38;
    final next = f?.hours.where((h) => h.when > Clock.unix && (h.feels ?? h.heat ?? 99) < 32).firstOrNull;
    return NearPage(
      title: w('Cool places'),
      said: now?.heat == null
          ? null
          : Text(
              [
                w('It feels like {t}.', {'t': a.heat(now!.feels ?? now.heat!)}),
                if (hot) w('Drink, and stay out of the sun.'),
                if (hot && next != null) w('Easier from {t}.', {'t': a.hour(next.when)}),
              ].join(' '),
              style: YfType.strong.copyWith(color: hot ? p.warn : p.inkSoft),
            ),
      sorts: const [
        NearSort('Inside', ['mall', 'library', 'museum', 'cinema', 'gallery', 'supermarket']),
        NearSort('Water to drink', ['water'], within: 3000),
        NearSort('Shade and green', ['park', 'garden', 'forest', 'nature_reserve']),
        NearSort('Into the water', ['swimming_pool', 'beach', 'lake', 'spring', 'waterfall'], within: 20000),
      ],
    );
  }
}
