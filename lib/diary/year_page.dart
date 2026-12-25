import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/hours.dart';
import '../core/bridge/api/sky.dart';
import '../core/bridge/api/visits.dart';
import '../core/clock.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/sizes.dart';
import 'diary.dart';

/// All days of a year, `2026`.
final yearProvider = FutureProvider.autoDispose.family<List<DiaryDay>, String>((ref, year) async {
  ref.watch(diaryProvider);
  final files = ref.watch(diaryFilesProvider), l = <DiaryDay>[];
  for (final d in await files.days()) {
    if (d.startsWith(year)) l.add(await partsOf(d, await files.read(d)));
  }
  return l;
});

/// Something worth to remember, with the day on which it was. Rules over the diary, no points and no contest.
class Badge {
  const Badge(this.id, this.icon, this.title, this.day);
  final String id, title, day;
  final IconData icon;
}

/// [all] with the oldest day first.
List<Badge> badgesOf(List<DiaryDay> all, Amounts a) {
  final out = <Badge>[];
  void once(String id, IconData icon, String title, bool Function(DiaryDay d) is_) {
    final d = all.where(is_).firstOrNull;
    if (d != null) out.add(Badge(id, icon, title, d.day));
  }

  once(
    'walk10',
    Ph.personSimpleWalk,
    w('{way} on foot in one day', {'way': a.within(10000)}),
    (d) => d.walked >= 10000,
  );
  once(
    'walk20',
    Ph.personSimpleHike,
    w('{way} on foot in one day', {'way': a.within(20000)}),
    (d) => d.walked >= 20000,
  );
  once(
    'bike50',
    Ph.bicycle,
    w('{way} by bike in one day', {'way': a.within(50000)}),
    (d) => d.parts.fold(0.0, (s, p) => s + (p.trip?.by == YfMovedBy.bike ? p.trip!.metres : 0)) >= 50000,
  );
  once(
    'high',
    Ph.mountains,
    w('Over {n} high', {'n': a.height(2000)}),
    (d) => d.seen.any((s) => (s.height ?? 0) >= 2000 && s.off < 40),
  );
  once('sunrise', Ph.sunHorizon, w('Outside at sunrise'), (d) {
    for (final p in d.parts) {
      final t = p.trip;
      if (t == null || t.line.isEmpty || t.by != YfMovedBy.walk) continue;
      final at = t.line.first;
      final date = yfDateAt(lon: at.$1, lat: at.$2, when: t.from);
      final rise = yfSunDay(lon: at.$1, lat: at.$2, date: date).rise;
      if (rise != null && t.from <= rise && t.to >= rise) return true;
    }
    return false;
  });
  once('five', Ph.mapPin, w('Seven places in one day'), (d) => d.visits.length >= 7);
  once('far', Ph.airplane, w('{way} in one day', {'way': a.within(1000000)}), (d) => d.metres >= 1000000);
  // A week without a hole.
  var run = 0;
  DateTime? last;
  for (final d in all) {
    final t = dateOf(d.day);
    run = last != null && t.difference(last).inHours.abs() <= 26 && d.walked >= 3000
        ? run + 1
        : (d.walked >= 3000 ? 1 : 0);
    last = t;
    if (run == 7) {
      out.add(Badge('week', Ph.calendarCheck, w('Seven days in a row on foot'), d.day));
      break;
    }
  }
  return out;
}

/// Kilometres, countries, the highest point, the longest walk and the favourite corner of a year.
class YearPage extends ConsumerStatefulWidget {
  const YearPage({super.key});
  @override
  ConsumerState<YearPage> createState() => _YearPageState();
}

class _YearPageState extends ConsumerState<YearPage> with OnMap {
  String _year = '${moment(Clock.unix).year}';
  DiarySums? _sums;

  @override
  void drawOnMap() {
    final f = _sums?.favourite;
    hands.mark([if (f != null) Pin(f, icon: 'favourite', id: 'f')]);
    if (f != null) hands.fly(f, zoom: 14.5);
  }

  DiarySums _count(List<DiaryDay> l) {
    final own = [
      for (final y in ref.read(yourPlacesProvider))
        if (y.role == 'home' || y.role == 'work') y.spot.at,
    ];
    return sumsOf(
      l,
      (p) => yfZone(lon: p.$1, lat: p.$2, when: Clock.unix).country,
      (p) => own.any((o) => metresBetween(o, p) < 250),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(yearProvider(_year), (_, n) {
      if (n.value != null) {
        _sums = _count(n.value!);
        redraw();
      }
    });
    final p = context.yf, a = ref.watch(amountsProvider);
    final days = ref.watch(diaryDaysProvider).value ?? const <String>[];
    final years = {'${moment(Clock.unix).year}', for (final d in days) d.substring(0, 4)}.toList()
      ..sort((a, b) => b.compareTo(a));
    final all = ref.watch(yearProvider(_year)).value, s = all == null ? null : _sums = _count(all);
    final names = ref.watch(landNamesProvider).value ?? const {};
    String date(String d) => a.day(dateOf(d).millisecondsSinceEpoch ~/ 1000 + 43200);
    final badges = all == null ? const <Badge>[] : badgesOf([...all]..sort((a, b) => a.day.compareTo(b.day)), a);
    Widget big(String n, String word) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(n, style: YfType.headline.copyWith(color: p.ink, fontSize: 30)),
          ),
          Text(word, style: YfType.caption.copyWith(color: p.inkSoft)),
        ],
      ),
    );
    return MapPage(
      head: PageTop(w('Your year')),
      children: [
        if (years.length > 1)
          YfChips<String>(
            scroll: true,
            value: _year,
            choices: [for (final y in years) YfChoice(y, y)],
            onChanged: (y) => setState(() => _year = y),
          ),
        if (s == null)
          const RowsComing(rows: 4)
        else if (s.days == 0)
          CalmCard(
            w('Nothing yet.'),
            icon: Ph.trophy,
            detail: w('With the diary on, this page fills by itself.'),
            action: w('To the diary'),
            onAction: () => context.push('/diary'),
          )
        else ...[
          YfCard(
            child: Column(
              spacing: 18,
              children: [
                Row(spacing: 14, children: [big(a.way(s.metres), w('on the way')), big(a.way(s.walked), w('on foot'))]),
                Row(
                  spacing: 14,
                  children: [
                    big('${s.days}', wn(s.days, 'day written down', 'days written down')),
                    big('${s.countries.length}', wn(s.countries.length, 'country', 'countries')),
                  ],
                ),
              ],
            ),
          ),
          YfCard.rows([
            if (s.longest > 500)
              YfRow(
                icon: Ph.personSimpleWalk,
                title: w('The longest walk: {way}', {'way': a.way(s.longest)}),
                detail: date(s.longestDay),
                onTap: () => context.push('/diary', extra: s.longestDay),
              ),
            if (s.highest case final double h when h > 0)
              YfRow(
                icon: Ph.mountains,
                title: w('The highest point: {n}', {'n': a.height(h)}),
                trailing: const SizedBox.shrink(),
              ),
            if (s.favourite case final Point f)
              YfRow(
                icon: Ph.heart,
                title: w('Your favourite corner'),
                detail: wn(s.favouriteTimes, 'one visit', '{n} visits'),
                onTap: () => context.push(
                  '/place',
                  extra: Spot(at: f, source: 'you'),
                ),
              ),
            if (s.countries.isNotEmpty)
              YfRow(
                icon: Ph.globe,
                title: s.countries.map((c) => names[c] ?? c).join(', '),
                trailing: const SizedBox.shrink(),
              ),
          ]),
          if (badges.isNotEmpty) ...[
            YfSection(w('Worth to remember')),
            YfCard.rows([
              for (final b in badges)
                YfRow(
                  icon: b.icon,
                  title: b.title,
                  detail: date(b.day),
                  onTap: () => context.push('/diary', extra: b.day),
                ),
            ]),
          ],
        ],
      ],
    );
  }
}
