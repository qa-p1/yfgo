import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/countries.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/money.dart' show countrySetting;
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';
import 'packing.dart';
import 'trip.dart';
import 'weather.dart';

/// The packing list, made from the weather, the days and the plan. What is ticked stays ticked when the list changes.
class PackPage extends ConsumerStatefulWidget {
  const PackPage({super.key, required this.trip});
  final String trip;
  @override
  ConsumerState<PackPage> createState() => _PackPageState();
}

class _PackPageState extends ConsumerState<PackPage> {
  final _own = TextEditingController();

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), p = context.yf, m = ref.watch(amountsProvider);
    if (t == null) return MapPage(head: PageTop(w('Packing list')), children: const []);
    final row = ref.watch(tripThings((t.id, 'pack'))).firstOrNull, all = ref.watch(countriesProvider).value ?? const {};
    List<String> of(String k) => (row?[k] as List?)?.whereType<String>().toList() ?? const [];
    final have = of('have'), own = of('own'), gone = of('gone');
    void put(Map<String, Object?> x) =>
        ref.read(trips).thing(t.id, 'pack', {...?row?.body, ...x}, id: '${t.id}-pack').ignore();
    void tick(String key) => put({
      'have': have.contains(key) ? (have.toList()..remove(key)) : [...have, key],
    });
    void add() {
      final x = _own.text.trim();
      _own.clear();
      if (x.isNotEmpty && !own.contains(x))
        put({
          'own': [...own, x],
        });
    }

    final home = ref.watch(roleProvider('home'))?.spot.at;
    final from = home == null
        ? ref.watch(setting(countrySetting))
        : yfZone(lon: home.$1, lat: home.$2, when: Clock.unix).country;
    final to = yfZone(lon: t.where.at.$1, lat: t.where.at.$2, when: Clock.unix).country;
    final weather = ref.watch(tripWeather(t.id));
    final sky = weather.value;
    final list = packFor(
      days: t.days,
      weather: sky,
      kinds: {for (final s in ref.watch(tripStops(t.id))) s.spot.kind},
      plugs: all[to]?.plugs ?? const [],
      homePlugs: all[from]?.plugs ?? const [],
      abroad: from.isNotEmpty && to.isNotEmpty && from != to,
      flies: ref.watch(tripThings((t.id, 'book'))).any((r) => r['kind'] == 'flight'),
      amounts: m,
    );
    Widget line(String key, IconData icon, String title, String why, {VoidCallback? remove}) {
      final on = have.contains(key);
      return PlainRow(
        lead: YfBadge(on ? PhBold.check : icon, filled: on),
        title: Text(
          title,
          style: YfType.strong.copyWith(
            color: on ? p.inkSoft : p.ink,
            decoration: on ? TextDecoration.lineThrough : null,
          ),
        ),
        under: why.isEmpty ? null : PlainRow.underText(context, why),
        trailing: YfIconButton(icon: Ph.x, label: w('Not needed: {thing}', {'thing': title}), onTap: remove),
        onTap: () => tick(key),
      );
    }

    final count = list.fold(own.length, (s, g) => s + g.$2.where((x) => !gone.contains(x.key)).length);
    final done = have
        .where(
          (k) =>
              own.contains(k.replaceFirst('own:', '')) ||
              list.any((g) => g.$2.any((x) => x.key == k && !gone.contains(k))),
        )
        .length;
    return MapPage(
      head: PageTop(
        w('Packing list'),
        actions: [
          if (gone.isNotEmpty)
            YfIconButton(icon: Ph.arrowCounterClockwise, label: w('Bring all back'), onTap: () => put({'gone': null})),
        ],
      ),
      children: [
        Text(
          [
            w('{n} of {all} packed.', {'n': done, 'all': count}),
            if (sky != null)
              sky.lastYear
                  ? w('A year ago it was {a} to {b} then.', {'a': m.heat(sky.low!), 'b': m.heat(sky.high!)})
                  : w('{a} to {b} are expected.', {'a': m.heat(sky.low!), 'b': m.heat(sky.high!)})
            else if (!weather.isLoading)
              w('The weather is not known now, so nothing for it is in the list.'),
          ].join(' '),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        for (final (title, things) in list)
          if (things.where((x) => !gone.contains(x.key)).toList() case final l when l.isNotEmpty) ...[
            YfSection(title),
            RowsCard([
              for (final x in l)
                line(
                  x.key,
                  x.icon,
                  x.title,
                  x.why,
                  remove: () => put({
                    'gone': [...gone, x.key],
                  }),
                ),
            ]),
          ],
        YfSection(w('Your own')),
        if (own.isNotEmpty)
          RowsCard([
            for (final x in own)
              line('own:$x', Ph.dotOutline, x, '', remove: () => put({'own': own.toList()..remove(x)})),
          ]),
        YfField(
          controller: _own,
          hint: w('Something else'),
          icon: Ph.plus,
          onPage: true,
          onSubmitted: (_) => add(),
          trailing: YfIconButton(icon: Ph.check, label: w('Add'), onTap: add),
        ),
      ],
    );
  }
}
