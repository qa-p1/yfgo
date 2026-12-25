import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart' show dbProvider;
import '../core/entries.dart';
import '../core/leave.dart';
import '../core/link/same.dart';
import '../core/lists.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../map/ui/place_row.dart';
import 'saved_page.dart';

/// Makes a list or changes one: its name, its face, its order, and what a list that fills itself looks for.
class ListPage extends ConsumerStatefulWidget {
  const ListPage({super.key, this.id});
  final String? id;
  @override
  ConsumerState<ListPage> createState() => _ListPageState();
}

/// What a list may be filled with by itself, by the groups of `assets/kinds.json`, and `cafe` because people ask for it.
const ruleKinds = [
  ('cafe', 'Cafes'),
  ('food', 'Food'),
  ('sight', 'Sights'),
  ('park', 'Parks'),
  ('shop', 'Shops'),
  ('fun', 'Going out'),
  ('stay', 'Hotels'),
  ('nature', 'Nature'),
];

class _ListPageState extends ConsumerState<ListPage> with Once {
  final _name = TextEditingController(), _note = TextEditingController(), _tag = TextEditingController();
  late String? _id = widget.id;
  String _icon = 'heart';
  String? _colour;
  bool _smart = false;
  ListRule _rule = const ListRule();
  List<String>? _order;

  PlaceList? get _list => ref.read(listsProvider).where((l) => l.id == _id).firstOrNull;

  @override
  void initState() {
    super.initState();
    final l = _list;
    if (l == null) return;
    _name.text = l.name;
    _note.text = l.note;
    _icon = l.icon;
    _colour = l.colour;
    _rule = l.rule ?? _rule;
    _tag.text = _rule.tag;
    _smart = l.rule != null;
  }

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    _tag.dispose();
    super.dispose();
  }

  ListRule get _now =>
      ListRule(kinds: _rule.kinds, within: _rule.within, rating: _rule.rating, been: _rule.been, tag: _tag.text.trim());

  Future<void> _keep() => once(() async {
    final lists = ref.read(placeLists), name = _name.text.trim(), out = leaver(context);
    final shown = ref.read(shownList.notifier);
    if (_id == null) {
      final id = await lists.make(name, icon: _icon, colour: _colour, rule: _smart ? _now : null);
      if (_note.text.trim().isNotEmpty) await lists.set(id, {'note': _note.text.trim()});
      shown.now(id);
    } else {
      await lists.set(_id!, {
        'name': name.isEmpty ? w('New list') : name,
        'note': _note.text.trim(),
        'icon': _icon,
        'colour': _colour,
        'order': ?_order,
        if (_list?.ask.isEmpty ?? true) 'rule': _smart ? _now.toJson() : null,
      });
    }
    out();
  });

  Future<void> _remove() => once(() async {
    final l = _list!,
        data = ref.read(dbProvider),
        shown = ref.read(shownList.notifier),
        out = leaver(context),
        page = Navigator.of(context).context;
    await ref.read(placeLists).remove(l.id);
    shown.now('all');
    out();
    if (page.mounted) {
      showYfToast(
        page,
        w('The list is gone. Its places are still saved.'),
        action: w('Undo'),
        onAction: () => data.undo(),
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final p = context.yf, l = ref.watch(listsProvider).where((l) => l.id == _id).firstOrNull;
    final all = ref.watch(yourPlacesProvider), m = ref.watch(amountsProvider);
    final here = l == null || _smart ? const <YourPlace>[] : placesOf(l, all, null);
    final order = _order;
    if (order != null) here.sort((a, b) => order.indexOf(a.id).compareTo(order.indexOf(b.id)));
    final question = l?.ask.isNotEmpty ?? false;
    void rule({List<String>? kinds, double? within, int? rating, bool? been, bool any = false}) => setState(
      () => _rule = ListRule(
        kinds: kinds ?? _rule.kinds,
        within: within ?? _rule.within,
        rating: rating ?? _rule.rating,
        been: any ? null : been ?? _rule.been,
        tag: _tag.text.trim(),
      ),
    );
    return MapPage(
      head: PageTop(
        _id == null ? w('New list') : w('Change the list'),
        actions: [
          if (l != null && !_smart && hasPage(ref, '/same'))
            YfIconButton(
              icon: Ph.usersThree,
              label: w('Fill it together'),
              onTap: () => context.push('/same', extra: (SameWhat.list, l.id, _name.text.trim())),
            ),
          if (l != null) YfIconButton(icon: Ph.trash, label: w('Remove this list'), onTap: _remove),
        ],
      ),
      bottom: YfPrimaryButton(label: _id == null ? w('Make the list') : w('Keep it'), icon: Ph.check, onTap: _keep),
      children: [
        YfField(controller: _name, onPage: true, hint: w('Rainy days, dates, for the children')),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in YfSwatch.values)
                    YfPress(
                      onTap: () => setState(() => _colour = s.name),
                      label: w('Colour {n}', {'n': s.index + 1}),
                      selected: _colour == s.name,
                      radius: YfRadii.chip,
                      child: SizedBox.square(
                        dimension: YfSize.minTap,
                        child: Center(
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(12)),
                            child: _colour == s.name ? Icon(PhBold.check, size: 17, color: s.on) : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final MapEntry(key: k, value: icon) in listIcons.entries)
                    YfPress(
                      onTap: () => setState(() => _icon = k),
                      label: w(k),
                      selected: _icon == k,
                      radius: YfRadii.chip,
                      color: _icon == k ? p.accentSoft : p.raised,
                      child: SizedBox.square(
                        dimension: YfSize.minTap,
                        child: Icon(icon, size: 20, color: _icon == k ? p.accentText : p.inkSoft),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        YfField(controller: _note, onPage: true, hint: w('A word about it'), lines: 2),
        if (!question)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                YfSwitchRow(
                  icon: Ph.sparkle,
                  title: w('It fills itself'),
                  detail: w('From the places that you saved, rated or were at'),
                  value: _smart,
                  onChanged: (v) => setState(() => _smart = v),
                ),
                if (_smart) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (k, name) in ruleKinds)
                        MapChip(
                          label: w(name),
                          raised: true,
                          on: _rule.kinds.contains(k),
                          onTap: () => rule(
                            kinds: _rule.kinds.contains(k)
                                ? [
                                    for (final x in _rule.kinds)
                                      if (x != k) x,
                                  ]
                                : [..._rule.kinds, k],
                          ),
                        ),
                    ],
                  ),
                  Text(w('Your stars, at least'), style: YfType.strong.copyWith(color: p.ink)),
                  YfSegmented<int>(
                    values: const [0, 3, 4, 5],
                    labels: [w('Any'), '3', '4', '5'],
                    value: _rule.rating,
                    onChanged: (v) => rule(rating: v),
                  ),
                  Text(w('How far from you'), style: YfType.strong.copyWith(color: p.ink)),
                  YfSegmented<double>(
                    values: const [0, 1000, 2000, 10000],
                    labels: [w('Any'), m.way(1000), m.way(2000), m.way(10000)],
                    value: _rule.within,
                    onChanged: (v) => rule(within: v),
                  ),
                  YfSegmented<int>(
                    values: const [0, 1, 2],
                    labels: [w('All'), w('Been there'), w('Not yet')],
                    value: _rule.been == null ? 0 : (_rule.been! ? 1 : 2),
                    onChanged: (v) => v == 0 ? rule(any: true) : rule(been: v == 1),
                  ),
                  YfField(controller: _tag, icon: Ph.tag, hint: w('With this tag of yours')),
                  Text(
                    wn(
                      [
                        for (final y in all)
                          if (_now.fits(y, null, groupOf: (k) => Kinds.of(k).group) || _rule.within > 0) y,
                      ].length,
                      '{n} place fits now',
                      '{n} places fit now',
                    ),
                    style: YfType.caption.copyWith(color: p.inkSoft),
                  ),
                ],
              ],
            ),
          ),
        if (l != null && !_smart && hasPage(ref, '/saved/share'))
          YfCard.rows([
            YfRow(
              icon: Ph.usersThree,
              title: l.shared.isEmpty ? w('Fill it with friends') : w('Shared with friends'),
              detail: w('No account. Changes go from device to device'),
              onTap: () => context.push('/saved/share', extra: l.id),
            ),
          ]),
        if (here.isNotEmpty)
          YfCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: here.length,
              onReorderItem: (a, b) {
                final ids = [for (final y in here) y.id];
                ids.insert(b, ids.removeAt(a));
                setState(() => _order = ids);
              },
              itemBuilder: (context, i) {
                final y = here[i];
                return Row(
                  key: ValueKey(y.id),
                  children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: Semantics(
                        label: w('Move {place}', {'place': y.title}),
                        child: SizedBox.square(
                          dimension: YfSize.minTap,
                          child: Icon(Ph.dotsSixVertical, size: 20, color: p.inkSoft),
                        ),
                      ),
                    ),
                    KindBadge(y.spot.kind, size: 32),
                    const SizedBox(width: 10),
                    Expanded(child: PlainRow.titleText(context, y.title, lines: 1)),
                    YfIconButton(
                      icon: Ph.x,
                      label: w('Take {place} off the list', {'place': y.title}),
                      onTap: () => ref.read(placeLists).put(y.spot, l!.id, on: false),
                    ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
