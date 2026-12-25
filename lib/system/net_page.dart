import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/net/client.dart';
import '../core/net/sources.dart';
import '../core/quiet.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'you_page.dart';

/// "Who yfgo talked to": everybody that was asked today, why and how often, as it happens, and a switch for each reason.
class NetPage extends ConsumerWidget {
  const NetPage({super.key});

  static const _signs = {
    Why.map: Ph.mapTrifold,
    Why.offline: Ph.downloadSimple,
    Why.search: Ph.magnifyingGlass,
    Why.picture: Ph.image,
    Why.story: Ph.bookOpen,
    Why.review: Ph.star,
    Why.weather: Ph.cloudSun,
    Why.way: Ph.path,
    Why.transit: Ph.train,
    Why.warning: Ph.warning,
    Why.layer: Ph.stack,
    Why.traffic: Ph.trafficSignal,
    Why.money: Ph.coins,
    Why.fuel: Ph.gasPump,
    Why.fix: Ph.pencilSimple,
    Why.together: Ph.usersThree,
    Why.link: Ph.link,
    Why.sky: Ph.airplane,
    Why.model: Ph.speakerHigh,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, s = ref.read(settingsProvider.notifier), m = ref.watch(amountsProvider);
    final alone = ref.watch(setting(onlyOffline)), off = ref.watch(setting(netOff));
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Who yfgo talked to')),
      children: [
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.airplaneTilt,
            title: w('Only offline'),
            detail: w('yfgo opens no connection at all'),
            value: alone,
            onChanged: (v) => s.put(onlyOffline, v),
          ),
          YfSwitchRow(
            icon: Ph.maskHappy,
            title: w('Leave no trace'),
            detail: w('Searches, places you open, trips and the diary are not written down until you switch it off'),
            value: ref.watch(setting(leaveNoTrace)),
            onChanged: (v) => s.put(leaveNoTrace, v),
          ),
        ]),
        ValueListenableBuilder(
          valueListenable: ref.watch(clientProvider).asked,
          builder: (context, all, _) {
            final l = [...all]..sort((a, b) => b.last.compareTo(a.last));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                YfSection(w('Today')),
                if (all.isNotEmpty) Text(askedToday(all), style: YfType.body.copyWith(color: p.inkSoft)),
                if (l.isEmpty)
                  CalmCard(w('Nobody was asked today.'), icon: Ph.shieldCheck)
                else
                  RowsCard([for (final a in l) _row(context, a, m)]),
              ],
            );
          },
        ),
        Text(
          w(
            'There is no account and no server of yfgo. Each of them sees the address of your internet connection, as every page on the internet does. For the weather and the air your place is rounded to 10 km.',
          ),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        YfSection(w('What may be asked')),
        YfCard.rows([
          for (final why in Why.values)
            YfSwitchRow(
              icon: _signs[why]!,
              title: why.say,
              value: !alone && !off.contains(why.name),
              onChanged: alone
                  ? null
                  : (v) => s.put(netOff, [
                      for (final x in off)
                        if (x != why.name) x,
                      if (!v) why.name,
                    ]),
            ),
        ]),
      ],
    );
  }

  Widget _row(BuildContext context, Asked a, Amounts m) {
    final who = Sources.of(a.host).name;
    return PlainRow(
      lead: YfBadge(_signs[a.why]!),
      title: PlainRow.titleText(context, who.isEmpty ? a.host : who),
      under: PlainRow.underText(
        context,
        [
          a.why.say,
          if (a.times > 0) '${wn(a.times, '{n} time', '{n} times')}, ${m.bytes(a.bytes)}',
          if (a.kept > 0) wn(a.kept, '{n} answer from this device', '{n} answers from this device'),
          if (who.isNotEmpty) a.host,
        ].join('\n'),
        lines: 6,
      ),
      trailing: Text(m.hour(a.last), style: YfType.numberSmall.copyWith(color: context.yf.inkSoft)),
    );
  }
}
