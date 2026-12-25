import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/hours.dart';
import '../core/leave.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

String _spans(YfDayHours d, Amounts a, int zone) {
  if (d.spans.isEmpty) return w('Closed');
  final all = d.spans.length == 1 && d.spans.first.to - d.spans.first.from >= 86400;
  if (all) return w('Open all day');
  return [
    for (final s in d.spans)
      '${a.hour(s.from, zone: zone)} ${w('to')} ${a.hour(s.to, zone: zone)}${s.open == YfOpen.maybe ? '?' : ''}',
  ].join(', ');
}

int _zone(YfPlace p) => OpenHours.zone(p.lon, p.lat, Clock.unix);

/// The days, with the usual hours on those that are perhaps a holiday.
List<YfDayHours> _days(YfPlace p, YfHours h, int from, int many) {
  final usual = OpenHours.usual(p.hours, p.lon, p.lat);
  return [
    for (final d in h.days(from: from, many: many))
      d.holiday == YfHoliday.maybe && usual != null
          ? YfDayHours(
              date: d.date,
              spans: usual.days(from: d.date, many: 1).first.spans,
              holiday: d.holiday,
            )
          : d,
  ];
}

/// "09:00 to 13:00, 14:00 to 18:00": also the break at noon is seen.
String? todaysHours(YfPlace p, Amounts a) {
  final h = OpenHours.of(p.hours, p.lon, p.lat);
  if (h == null) return null;
  final d = _days(p, h, yfDateAt(lon: p.lon, lat: p.lat, when: Clock.unix), 1).first;
  return w('Today {hours}', {'hours': _spans(d, a, _zone(p))});
}

/// What a holiday in the next days changes, null when there is none.
String? holidaySays(YfPlace p) {
  final h = OpenHours.of(p.hours, p.lon, p.lat);
  if (h == null) return null;
  final today = yfDateAt(lon: p.lon, lat: p.lat, when: Clock.unix);
  for (final (i, d) in h.days(from: today, many: 3).indexed) {
    if (d.holiday == YfHoliday.no) continue;
    final when = i == 0
        ? w('Today')
        : i == 1
        ? w('Tomorrow')
        : OpenHours.weekday((d.date + 3) % 7);
    if (d.holiday == YfHoliday.maybe) return w('{when} may be a holiday, ask first', {'when': when});
    return d.spans.isEmpty
        ? w('{when} is a holiday, closed', {'when': when})
        : w('{when} is a holiday', {'when': when});
  }
  return null;
}

/// The hours of the next seven days, with holidays, by the clock of the place.
void showHours(BuildContext context, Spot s) {
  final p = s.about!, h = OpenHours.of(p.hours, p.lon, p.lat);
  showYfSheet<void>(
    context,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final a = ref.watch(amountsProvider), ink = context.yf.ink;
        final today = yfDateAt(lon: p.lon, lat: p.lat, when: Clock.unix), z = _zone(p);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(w('Hours of {place}', {'place': s.title}), style: YfType.heading.copyWith(color: ink)),
            if (h == null) Text(p.hours, style: YfType.body.copyWith(color: ink)),
            if (h != null)
              for (final (i, d) in _days(p, h, today, 7).indexed)
                MergeSemantics(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      Expanded(
                        child: Text(
                          [
                            i == 0 ? w('Today') : OpenHours.weekday((d.date + 3) % 7),
                            if (d.holiday == YfHoliday.yes) w('holiday'),
                            if (d.holiday == YfHoliday.maybe) w('perhaps a holiday'),
                          ].join(', '),
                          style: YfType.strong.copyWith(color: ink),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _spans(d, a, z),
                          textAlign: TextAlign.end,
                          style: YfType.body.copyWith(color: d.spans.isEmpty ? context.yf.inkSoft : ink),
                        ),
                      ),
                    ],
                  ),
                ),
            for (final n in {
              for (final d in h?.days(from: today, many: 7) ?? const <YfDayHours>[])
                for (final x in d.spans)
                  if (x.note.isNotEmpty) x.note,
            })
              PlainRow.underText(context, n, lines: 4),
            PlainRow.underText(
              context,
              w('By the clock of the place, as it is written in the map. yfgo never guesses hours.'),
              lines: 3,
            ),
            if (hasPage(ref, '/fix/place'))
              YfQuietButton(
                label: w('They are wrong'),
                icon: Ph.pencilSimple,
                onTap: () {
                  leave(context);
                  context.push('/fix/place', extra: s);
                },
              ),
          ],
        );
      },
    ),
  );
}
