import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/kind_colours.dart';
import '../map/looks/inks.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'warnings.dart';

String _colour(int level) => Inks.air[const [1, 3, 4][level]];

/// Earthquakes, storms, floods and fires of now, the ones near you first.
class WarningsPage extends ConsumerStatefulWidget {
  const WarningsPage({super.key});
  @override
  ConsumerState<WarningsPage> createState() => _WarningsPageState();
}

class _WarningsPageState extends ConsumerState<WarningsPage> with OnMap {
  WarnKind? _only;
  String _open = '';

  @override
  List<String> get overlays => const ['dots'];

  List<Warning> get _list => [
    for (final x in ref.read(warningsProvider).value ?? const <Warning>[])
      if (_only == null || x.kind == _only) x,
  ];

  @override
  void drawOnMap() {
    hands.put(
      'dots',
      collection([
        for (final x in _list.reversed)
          pointAt(x.at, {
            'c': _colour(x.level),
            'r': x.kind == WarnKind.quake ? 3 + x.size * 1.4 : 7 + x.level * 2,
            'id': 'd${x.id}',
          }),
      ]),
    );
  }

  @override
  bool onMapTap(MapTap tap) {
    final cam = hands.cam.value;
    if (cam == null) return false;
    final l = _list..sort((a, b) => metresBetween(a.at, tap.at).compareTo(metresBetween(b.at, tap.at)));
    // About a finger at this zoom.
    if (l.isEmpty || metresBetween(l.first.at, tap.at) > 78271.5 / (1 << cam.zoom.floor()) * 40) return false;
    setState(() => _open = l.first.id);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(warningsProvider, (_, _) => redraw());
    final p = context.yf, a = ref.watch(amountsProvider), all = ref.watch(warningsProvider);
    final me = ref.watch(meProvider.select((m) => m.at)), l = _list;
    final near = me == null ? const <Warning>[] : nearOf(all.value ?? const [], me);
    final open = l.where((x) => x.id == _open).firstOrNull;
    if (me != null) {
      l.sort((x, y) {
        final nx = near.contains(x), ny = near.contains(y);
        if (nx != ny) return nx ? -1 : 1;
        return x.level != y.level
            ? y.level.compareTo(x.level)
            : metresBetween(x.at, me).compareTo(metresBetween(y.at, me));
      });
    }
    Widget row(Warning x) => YfRow(
      icon: x.icon,
      title: x.kind == WarnKind.quake ? '${x.size.toStringAsFixed(1)}  ${x.title}' : x.title,
      detail: [
        if (x.detail.isNotEmpty) x.detail,
        if (me != null) a.way(metresBetween(me, x.at)),
        w('{t} ago', {'t': a.time((Clock.unix - x.when).clamp(60, 1 << 30).toDouble())}),
      ].join(', '),
      trailing: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: colourOf(_colour(x.level)), shape: BoxShape.circle),
      ),
      onTap: () {
        setState(() => _open = x.id);
        hands.fly(x.at, zoom: 5.5, pitch: 0);
      },
    );
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Earthquakes, storms, fires')),
          if (all.hasValue)
            Text(
              me == null
                  ? wn(l.length, 'One in the world now', '{n} in the world now')
                  : near.isEmpty
                  ? w('Nothing near you.')
                  : wn(near.length, 'One is near you.', '{n} are near you.'),
              style: YfType.strong.copyWith(color: near.isEmpty ? p.inkSoft : p.warn),
            ),
        ],
      ),
      children: [
        if (open != null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text('${open.word}: ${open.title}', style: YfType.strong.copyWith(color: p.ink)),
                if (open.detail.isNotEmpty) Text(open.detail, style: YfType.body.copyWith(color: p.inkSoft)),
                YfQuietButton(
                  label: w('Read the report'),
                  icon: Ph.arrowSquareOut,
                  onTap: () => openOut(context, open.link),
                ),
              ],
            ),
          ),
        YfChips<WarnKind?>(
          scroll: true,
          value: _only,
          choices: [
            YfChoice(null, w('All')),
            for (final k in WarnKind.values)
              if ((all.value ?? const []).any((x) => x.kind == k))
                YfChoice(k, Warning(id: '', kind: k, title: '', at: (0, 0), when: 0).word),
          ],
          onChanged: (x) {
            setState(() => _only = x);
            redraw();
          },
        ),
        if (all.isLoading && !all.hasValue)
          const RowsComing(rows: 5)
        else if (all.hasError && !all.hasValue)
          CalmCard(
            AppFailure.of(all.error!).say,
            icon: Ph.cloudSlash,
            action: w('Try again'),
            onAction: () => ref.invalidate(warningsProvider),
          )
        else
          YfCard.rows([for (final x in l.take(60)) row(x)]),
        if (ref.read(meProvider).at != null)
          YfQuietButton(label: w('Numbers for help'), icon: Ph.phone, onPage: true, onTap: () => context.push('/sos')),
        Text(
          w('By USGS and GDACS. Follow what your own country says.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

/// One line on the start page when something is near you. Nothing else, and it goes when it is read.
class WarningNear extends ConsumerWidget {
  const WarningNear({super.key});
  static const _seen = Setting<List<String>>('sky.seen', []);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(setting(onlyOffline))) return const SizedBox.shrink();
    final at = ref.watch(meProvider.select((m) => m.at == null ? null : (m.at!.$1.round(), m.at!.$2.round())));
    if (at == null) return const SizedBox.shrink();
    final me = ref.read(meProvider).at!, seen = ref.watch(setting(_seen));
    final l = nearOf(ref.watch(warningsProvider).value ?? const [], me).where((x) => !seen.contains(x.id)).toList();
    if (l.isEmpty) return const SizedBox.shrink();
    final x = l.first, a = ref.watch(amountsProvider);
    return YfCard.rows([
      YfRow(
        icon: x.icon,
        title: x.kind == WarnKind.quake ? '${x.word} ${x.size.toStringAsFixed(1)}' : x.title,
        detail: '${x.title}, ${a.way(metresBetween(me, x.at))}',
        trailing: YfIconButton(
          icon: Ph.x,
          label: w('Close'),
          onTap: () =>
              ref.read(settingsProvider.notifier).put(_seen, [...seen.reversed.take(30).toList().reversed, x.id]),
        ),
        onTap: () => context.push('/warnings'),
      ),
    ]);
  }
}
