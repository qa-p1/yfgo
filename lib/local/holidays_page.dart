import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/hours.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';

/// Holidays of the next days at a place: days since 1970, and whether it is sure.
List<(int, bool)> holidaysAhead(Point at, int today, {int days = 180}) => [
  for (var d = today; d < today + days; d++)
    if (yfHoliday(lon: at.$1, lat: at.$2, date: d) case final YfHoliday h when h != YfHoliday.no)
      (d, h == YfHoliday.yes),
];

/// Days on which shops close and streets fill.
class HolidaysPage extends ConsumerWidget {
  const HolidaysPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final at = ref.watch(meProvider.select((m) => m.at)) ?? ref.read(mapProvider).middle;
    final z = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix), today = (Clock.unix + z.offset) ~/ 86400;
    final l = holidaysAhead(at, today);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Festivals and holidays')),
          Text(
            w('Offices and banks close, and streets near temples, mosques and markets fill up.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        if (l.isEmpty)
          Text(w('None is known for this country.'), style: YfType.body.copyWith(color: p.inkSoft))
        else
          YfCard.rows([
            for (final (d, sure) in l)
              YfRow(
                icon: sure ? Ph.confetti : Ph.moonStars,
                title: a.day(d * 86400 + 43200, zone: 0),
                detail: [
                  if (d == today)
                    w('today')
                  else if (d == today + 1)
                    w('tomorrow')
                  else
                    wn(d - today, 'in one day', 'in {n} days'),
                  sure ? w('public holiday') : w('a feast or a day of some states, it may move by a day'),
                ].join(', '),
                trailing: const SizedBox.shrink(),
              ),
          ]),
        if (hasPage(ref, '/directions/avoid'))
          YfQuietButton(
            label: w('Keep a street out of my ways'),
            icon: Ph.prohibit,
            onPage: true,
            onTap: () => context.push('/directions/avoid'),
          ),
      ],
    );
  }
}
