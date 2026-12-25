import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/lists.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/kinds.dart';
import '../map/ui/place_row.dart';
import 'saved_page.dart';

/// What the person keeps about one place: its lists, their stars, their tags.
class ChoosePage extends ConsumerStatefulWidget {
  const ChoosePage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<ChoosePage> createState() => _ChoosePageState();
}

class _ChoosePageState extends ConsumerState<ChoosePage> {
  final _tag = TextEditingController();

  @override
  void dispose() {
    _tag.dispose();
    super.dispose();
  }

  void _addTag(String t) {
    final tag = t.trim().replaceFirst(RegExp('^#+'), '');
    if (tag.isEmpty) return;
    final now = ref.read(yourPlaceProvider(widget.spot))?.tags ?? const <String>[];
    _tag.clear();
    if (now.any((x) => x.toLowerCase() == tag.toLowerCase())) return;
    ref.read(yourPlaces).set(widget.spot, {
      'tags': [...now, tag],
    }).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.spot, p = context.yf, y = ref.watch(yourPlaceProvider(s)), yours = ref.read(yourPlaces);
    final lists = ref.watch(listsProvider).where((l) => !l.smart).toList();
    // Tags of other places, to tap instead of typing.
    final known = {for (final x in ref.watch(yourPlacesProvider)) ...x.tags}.difference({...?y?.tags}).take(8);
    return MapPage(
      head: PageTop(y?.title ?? titleOf(s)),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Text(w('Your stars'), style: YfType.strong.copyWith(color: p.ink)),
              Stars(y?.rating ?? 0, onChanged: (n) => yours.set(s, {'rating': n, if (n > 0) 'been': true}).ignore()),
              Text(w('Only you see them.'), style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
        ),
        YfSection(w('In your lists')),
        YfCard.rows([
          for (final l in lists)
            PlainRow(
              lead: ListFace(l),
              title: PlainRow.titleText(context, l.name),
              trailing: YfSwitch(
                value: y?.lists.contains(l.id) ?? false,
                onChanged: (v) => ref.read(placeLists).put(s, l.id, on: v).ignore(),
              ),
              onTap: () => ref.read(placeLists).put(s, l.id, on: !(y?.lists.contains(l.id) ?? false)).ignore(),
            ),
          YfRow(
            icon: Ph.plus,
            title: w('New list'),
            onTap: () async {
              final had = {for (final l in lists) l.id}, put = ref.read(placeLists);
              await context.push('/saved/list');
              if (!mounted) return;
              final made = ref.read(listsProvider).where((l) => !l.smart && !had.contains(l.id)).firstOrNull;
              if (made != null) unawaited(put.put(s, made.id, on: true));
            },
          ),
        ]),
        YfSection(w('Your tags')),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (y?.tags.isNotEmpty ?? false)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in y!.tags)
                      MapChip(
                        icon: Ph.x,
                        label: t,
                        on: true,
                        onTap: () => yours.set(s, {
                          'tags': [
                            for (final x in y.tags)
                              if (x != t) x,
                          ],
                        }).ignore(),
                      ),
                  ],
                ),
              YfField(controller: _tag, icon: Ph.tag, hint: w('Outside seats, quiet, with dog'), onSubmitted: _addTag),
              if (known.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final t in known) MapChip(label: t, raised: true, onTap: () => _addTag(t))],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Five stars to tap. The same star again takes them away.
class Stars extends StatelessWidget {
  const Stars(this.value, {super.key, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 1; i <= 5; i++)
        YfIconButton(
          icon: i <= value ? PhFill.star : Ph.star,
          iconColor: i <= value ? context.yf.accent : context.yf.inkSoft,
          label: wn(i, '{n} star', '{n} stars'),
          onTap: () => onChanged(i == value ? 0 : i),
        ),
    ],
  );
}
