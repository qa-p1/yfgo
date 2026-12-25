import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/garage.dart';
import '../core/net/client.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tried.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../world/regions.dart';
import 'units_page.dart';

/// "You": the four large ways in, then everything that can be set, each with what it is set to now.
class YouPage extends ConsumerWidget {
  const YouPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(featuresProvider).value ?? const <FeatureGroup>[], tried = ref.watch(triedProvider);
    final n = all.fold(0, (s, g) => s + g.list.length);
    final seen = all.fold(0, (s, g) => s + g.list.where((f) => tried.contains(f.id)).length);
    final saved = ref.watch(regionsProvider).where((r) => !r.auto).toList();
    final bytes = saved.fold(0, (s, r) => s + r.size);
    final amounts = ref.watch(amountsProvider), cars = ref.watch(garageProvider);

    Widget row(String to, IconData icon, String title, [String? under]) => PlainRow(
      lead: YfBadge(icon),
      title: PlainRow.titleText(context, title),
      under: under == null || under.isEmpty ? null : PlainRow.underText(context, under),
      onTap: () => context.push(to),
    );
    final cards = [
      [
        ('/look', Ph.palette, w('Colours and icon'), w(ref.watch(setting(colourSetting)))),
        ('/layers', Ph.stack, w('How the map looks'), w(ref.watch(setting(lookSetting)))),
        ('/guide/voice', Ph.speakerHigh, w('Voice'), ''),
        ('/garage', Ph.car, w('Your vehicles'), cars.map((c) => c.title).join(', ')),
        ('/units', Ph.ruler, w('Units'), unitsNow(ref)),
        ('/walk/units', Ph.footprints, w('How far is a walk?'), ''),
        ('/language', Ph.translate, w('Language'), Words.languages[Words.language] ?? ''),
      ],
      [
        ('/net', Ph.shieldCheck, w('Who yfgo talked to'), ''),
        ('/devices', Ph.laptop, w('Your devices'), w('No account')),
        ('/backup', Ph.fileLock, w('Backup'), w('Everything in one file that you own')),
        ('/keys', Ph.key, w('Keys'), w('Live traffic with your own free key')),
        ('/widgets', Ph.squaresFour, w('Widgets, lock screen, watch'), ''),
        ('/import', Ph.downloadSimple, w('Move in from another app'), ''),
      ],
      [
        ('/fix', Ph.pencilSimple, w('Fix the map'), w('Add what is missing, for everyone')),
        ('/sources', Ph.usersThree, w('Who made this map'), ''),
        ('/about', Ph.info, w('About yfgo'), ''),
      ],
    ];
    return MapPage(
      head: Text(w('Your maps, your rules.'), style: YfType.display.copyWith(color: context.yf.ink)),
      children: [
        _Tiles([
          (
            '/features',
            Ph.sparkle,
            w('Everything it does'),
            n == 0 ? '' : w('{seen} of {all} seen', {'seen': seen, 'all': n}),
          ),
          (
            '/offline',
            Ph.downloadSimple,
            w('Offline maps'),
            saved.isEmpty
                ? w('None yet')
                : wn(saved.length, '{n} map, {size}', '{n} maps, {size}', {'size': amounts.bytes(bytes)}),
          ),
          ('/diary', Ph.footprints, w('Your diary'), w('Only on your devices')),
          ('/tools', Ph.ruler, w('All tools'), w('Measure, shade and more')),
        ]),
        for (final (i, c) in cards.indexed)
          if (c.where((x) => hasPage(ref, x.$1)).toList() case final l when l.isNotEmpty)
            RowsCard(key: ValueKey(i), [
              for (final x in l)
                if (x.$1 == '/net')
                  ValueListenableBuilder(
                    key: const ValueKey('net'),
                    valueListenable: ref.watch(clientProvider).asked,
                    builder: (context, asked, _) => row(x.$1, x.$2, x.$3, askedToday(asked)),
                  )
                else
                  row(x.$1, x.$2, x.$3, x.$4),
            ]),
      ],
    );
  }
}

/// How many questions went out today, in one line.
String askedToday(List<Asked> l) {
  final n = l.fold(0, (s, a) => s + a.times);
  return n == 0
      ? w('Nobody today')
      : wn(n, '{n} question today, none about you', '{n} questions today, none about you');
}

/// Two in a row on a phone.
class _Tiles extends ConsumerWidget {
  const _Tiles(this.list);
  final List<(String, IconData, String, String)> list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, l = list.where((x) => hasPage(ref, x.$1)).toList();
    Widget tile((String, IconData, String, String) x) => YfPress(
      onTap: () => context.push(x.$1),
      color: p.surface,
      radius: YfRadii.card,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: [
            YfBadge(x.$2),
            const SizedBox(height: 14),
            PlainRow.titleText(context, x.$3),
            if (x.$4.isNotEmpty) PlainRow.underText(context, x.$4),
          ],
        ),
      ),
    );
    return Column(
      spacing: 10,
      children: [
        for (var i = 0; i < l.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Expanded(child: tile(l[i])),
                if (i + 1 < l.length) Expanded(child: tile(l[i + 1])),
              ],
            ),
          ),
      ],
    );
  }
}
