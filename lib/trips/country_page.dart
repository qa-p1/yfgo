import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/hours.dart';
import '../core/clock.dart';
import '../core/countries.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'trip.dart';

/// "Good to know": emergency numbers, plugs, water, tips, money, the side of the street and the next holidays of a country.
class CountryPage extends ConsumerWidget {
  const CountryPage({super.key, this.at});
  final Point? at;

  static Map<String, (String, IconData)> get _help => {
    'all': (w('Emergency'), Ph.phoneCall),
    'doctor': (w('Ambulance'), Ph.firstAidKit),
    'police': (w('Police'), Ph.shieldCheck),
    'fire': (w('Fire brigade'), Ph.fire),
    'mountain': (w('Mountain rescue'), Ph.mountains),
  };

  /// The holidays of the next months at a place, as days since 1970.
  static List<int> holidays(Point at, {int most = 5}) {
    final today = Clock.unix ~/ 86400;
    return [
      for (var d = today; d < today + 200; d++)
        if (yfHoliday(lon: at.$1, lat: at.$2, date: d) == YfHoliday.yes) d,
    ].take(most).toList();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, here = at ?? ref.watch(meProvider.select((m) => m.at));
    final code = here == null ? '' : yfZone(lon: here.$1, lat: here.$2, when: Clock.unix).country;
    final all = ref.watch(countriesProvider).value, c = all?[code];
    if (all == null) return MapPage(head: PageTop(w('Good to know')), children: const [RowsComing()]);
    if (c == null || here == null) {
      return MapPage(
        head: PageTop(w('Good to know')),
        children: [
          CalmCard(
            w('Nothing is known for this place.'),
            icon: Ph.info,
            detail: here == null ? w('yfgo needs to know where you are, or a trip.') : null,
          ),
        ],
      );
    }
    final days = holidays(here);
    Widget said(String key, IconData icon, String title) => YfCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(icon, size: 22, color: p.inkSoft),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(title, style: YfType.strong.copyWith(color: p.ink)),
                Text(c.guide[key]!, style: YfType.body.copyWith(color: p.inkSoft)),
              ],
            ),
          ),
        ],
      ),
    );
    final facts = [
      if (c.plugs.isNotEmpty)
        (
          Ph.plug,
          w('Plugs {letters}', {'letters': c.plugs.join(', ')}),
          c.volts.isEmpty ? '' : w('{n} volts', {'n': c.volts}),
        ),
      if (c.money.isNotEmpty) (Ph.coins, w('Money'), c.money.join(', ')),
      if (c.side.isNotEmpty)
        (Ph.steeringWheel, c.side == 'left' ? w('People drive on the left') : w('People drive on the right'), ''),
      if (c.call.isNotEmpty) (Ph.phone, w('Numbers begin with {n}', {'n': c.call}), ''),
    ];
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Good to know in {country}', {'country': c.page})),
      children: [
        if (c.help.isNotEmpty)
          RowsCard([
            for (final e in _help.entries)
              if (c.help[e.key] case final n?)
                PlainRow(
                  lead: YfBadge(e.value.$2),
                  title: PlainRow.titleText(context, e.value.$1),
                  trailing: Text(n.join(', '), style: YfType.number.copyWith(color: p.accentText)),
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: n.first)).ignore(),
                ),
          ])
        else
          CalmCard(w('The emergency numbers are not known here.'), icon: Ph.phoneX),
        if (facts.isNotEmpty)
          RowsCard([
            for (final f in facts)
              PlainRow(
                lead: YfBadge(f.$1),
                title: PlainRow.titleText(context, f.$2),
                under: f.$3.isEmpty ? null : PlainRow.underText(context, f.$3),
              ),
          ]),
        if (days.isNotEmpty)
          RowsCard([
            for (final d in days)
              PlainRow(
                lead: const YfBadge(Ph.confetti),
                title: PlainRow.titleText(context, dayName(d)),
                under: PlainRow.underText(context, w('Public holiday')),
              ),
          ]),
        for (final (key, icon, title) in [
          ('water', Ph.drop, w('Water')),
          ('tip', Ph.handCoins, w('Tips')),
          ('plug', Ph.plug, w('Electricity')),
          ('ways', Ph.handshake, w('Manners')),
          ('holidays', Ph.calendarBlank, w('Holidays')),
        ])
          if (c.guide.containsKey(key)) said(key, icon, title),
        PlainRow(
          lead: const YfBadge(Ph.info),
          title: PlainRow.titleText(context, w('From Wikidata and Wikivoyage')),
          under: PlainRow.underText(
            context,
            w('Written by travellers, in English. CC BY-SA 4.0. Tap to read the whole guide.'),
            lines: 3,
          ),
          onTap: () => launchUrl(
            Uri.https('en.wikivoyage.org', '/wiki/${c.page.replaceAll(' ', '_')}'),
            mode: LaunchMode.externalApplication,
          ).ignore(),
        ),
      ],
    );
  }
}
