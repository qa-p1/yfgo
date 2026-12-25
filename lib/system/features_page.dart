import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/tried.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

const _signs = {
  'map': PhFill.stack,
  'smart': PhFill.lightbulb,
  'fast': PhFill.lightning,
  'find': PhFill.magnifyingGlass,
  'place': PhFill.mapPin,
  'go': PhFill.navigationArrow,
  'drive': PhFill.car,
  'walk': PhFill.personSimpleWalk,
  'bike': PhFill.bicycle,
  'transit': PhFill.train,
  'vehicle': PhFill.gasPump,
  'offline': PhFill.downloadSimple,
  'saved': PhFill.bookmarkSimple,
  'trips': PhFill.suitcaseRolling,
  'diary': PhFill.footprints,
  'together': PhFill.usersThree,
  'outdoor': PhFill.mountains,
  'sky': PhFill.cloudSun,
  'tools': PhFill.ruler,
  'make': PhFill.palette,
  'local': PhFill.translate,
  'fix': PhFill.pencilSimple,
  'safe': PhFill.shieldCheck,
  'pc': PhFill.desktop,
  'system': PhFill.deviceMobile,
  'private': PhFill.lock,
  'fun': PhFill.sparkle,
};

/// "Everything it does": a list one can look in, with a way to try each thing at once.
class FeaturesPage extends ConsumerStatefulWidget {
  const FeaturesPage({super.key});
  @override
  ConsumerState<FeaturesPage> createState() => _FeaturesPageState();
}

class _FeaturesPageState extends ConsumerState<FeaturesPage> {
  final _text = TextEditingController();
  String _open = '';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(featuresProvider).value ?? const <FeatureGroup>[], tried = ref.watch(triedProvider);
    final n = all.fold(0, (s, g) => s + g.list.length);
    final seen = all.fold(0, (s, g) => s + g.list.where((f) => tried.contains(f.id)).length);
    final words = _text.text.toLowerCase().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    final where = {
      for (final e in ref.watch(entriesProvider))
        for (final f in e.features) f: e.route,
    };
    final groups = [
      for (final g in all)
        (
          g,
          [
            for (final f in g.list)
              if (words.every(('${w(f.title)} ${w(f.text)} ${f.title}').toLowerCase().contains)) f,
          ],
        ),
    ].where((x) => x.$2.isNotEmpty).toList();
    return MapPage(
      rest: SheetRest.full,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(w('Everything it does')),
          YfField(
            controller: _text,
            hint: w('Search {n} things', {'n': n}),
            icon: Ph.magnifyingGlass,
            onPage: true,
            onChanged: (_) => setState(() {}),
            trailing: words.isEmpty
                ? null
                : YfIconButton(icon: Ph.x, label: w('Clear'), onTap: () => setState(_text.clear)),
          ),
        ],
      ),
      children: [
        Text(
          w('{seen} of {all} seen. A tick works with no internet, a globe needs it.', {'seen': seen, 'all': n}),
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
        if (words.isEmpty)
          YfCard.rows([
            YfSwitchRow(
              icon: Ph.sparkle,
              title: w('Something new now and then'),
              detail: w('One small card in three days, when it could help'),
              value: ref.watch(setting(discoverOn)),
              onChanged: (v) => ref.read(settingsProvider.notifier).put(discoverOn, v),
            ),
          ]),
        if (n > 0 && groups.isEmpty) CalmCard(w('Not in the list.'), detail: w('Try another word for it.')),
        for (final (g, list) in groups) _group(g, list, where, tried, words.isNotEmpty || _open == g.id),
      ],
    );
  }

  Widget _group(FeatureGroup g, List<Feature> list, Map<String, String> where, Set<String> tried, bool open) {
    final p = context.yf;
    return YfCard(
      key: ValueKey(g.id),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 3,
        children: [
          Semantics(
            expanded: open,
            child: PlainRow(
              lead: YfBadge(_signs[g.id] ?? PhFill.sparkle),
              title: PlainRow.titleText(context, w(g.title)),
              trailing: Row(
                spacing: 8,
                children: [
                  Text('${list.length}', style: YfType.numberSmall.copyWith(color: p.inkSoft)),
                  Icon(open ? Ph.caretUp : Ph.caretDown, size: 16, color: p.inkFaint),
                ],
              ),
              onTap: () => setState(() => _open = open ? '' : g.id),
            ),
          ),
          if (open)
            for (final f in list)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(w(f.title), style: YfType.strong.copyWith(color: p.ink)),
                          Text(w(f.text), style: YfType.caption.copyWith(color: p.inkSoft)),
                        ],
                      ),
                    ),
                    Semantics(
                      label: [w('Needs the internet'), w('Works offline'), w('Works offline, better online')][f.net],
                      child: Icon(
                        f.net == 0 ? Ph.globe : PhBold.check,
                        size: 17,
                        color: f.net == 0 ? p.inkFaint : p.accentText,
                      ),
                    ),
                    if (where[f.id] case final to?)
                      YfQuietButton(
                        label: tried.contains(f.id) ? w('Open') : w('Try'),
                        onTap: () => context.push(to),
                        expand: false,
                      ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
