import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import 'core/entries.dart';
import 'core/sheet/map_page.dart';
import 'core/sheet/map_sheet.dart';
import 'core/ui/chip.dart';
import 'core/words/words.dart';
import 'map/kinds.dart';
import 'search/search.dart';

/// The start: the map, one field, one row of chips. The parts of the app put their one line or card here through
/// [homeCards], and never anything on the map itself.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final over = [for (final p in ref.watch(partsProvider)) ...p.over];
    return MapPage(
      rest: SheetRest.low,
      onMap: over.isEmpty ? null : Stack(children: over),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(child: SearchField(onTap: () => Search.ask(context))),
              YfPress(
                onTap: () => context.push('/search?mic=1'),
                label: w('Speak'),
                radius: 17,
                color: context.yf.surface,
                child: SizedBox.square(
                  dimension: 52,
                  child: Center(child: Icon(Ph.microphone, size: 21, color: context.yf.ink)),
                ),
              ),
            ],
          ),
          const HomeChips(),
        ],
      ),
      children: [for (final c in ref.watch(homeCards)) c],
    );
  }
}

/// Cards of the start page, in order. `parts.dart` fills it.
final homeCards = Provider<List<Widget>>((ref) => const []);

/// The chip that comes first, "Home, 24 min": where the person goes next. Given by `core/next.dart`.
final nextChip = Provider<Widget?>((ref) => null);

/// Looks like the field of search and opens it.
class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return YfPress(
      onTap: onTap,
      radius: 19,
      color: p.surface,
      label: w('Search'),
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            spacing: 10,
            children: [
              Icon(Ph.magnifyingGlass, size: 21, color: p.inkSoft),
              Expanded(
                child: Text(
                  w('Where to?'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.body.copyWith(color: p.inkSoft, fontSize: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomeChips extends ConsumerWidget {
  const HomeChips({super.key});

  /// Words of the chips, in English, with the kind they show.
  static const kinds = {
    'Food': 'restaurant',
    'Coffee': 'cafe',
    'Cash': 'atm',
    'Fuel': 'fuel',
    'Pharmacy': 'pharmacy',
    'Toilets': 'toilets',
    'Hospital': 'hospital',
    'Park': 'park',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(nextChip);
    final chips = [
      ?next,
      for (final MapEntry(key: word, value: k) in kinds.entries)
        MapChip(icon: Kinds.of(k).icon, label: w(word), onTap: () => Search.near(context, k)),
    ];
    if (MapPage.atSide(MediaQuery.sizeOf(context))) return Wrap(spacing: 8, runSpacing: 8, children: chips);
    return SizedBox(
      height: YfSize.minTap,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // The row runs to the edges of the sheet.
        clipBehavior: Clip.none,
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => chips[i],
      ),
    );
  }
}
