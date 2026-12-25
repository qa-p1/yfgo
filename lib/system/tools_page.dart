import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

/// The words of an entry as one piece of text to look in: its name in this language and in English, and its other words.
bool entryFits(Entry e, String asked) {
  final text = '${w(e.title)} ${e.title} ${e.words}'.toLowerCase();
  return asked.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
}

/// "All tools": every one of them with its sign, three in a row, and a field that finds one by what it is for.
class ToolsPage extends ConsumerStatefulWidget {
  const ToolsPage({super.key});
  @override
  ConsumerState<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends ConsumerState<ToolsPage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, asked = _text.text.trim();
    // While somebody looks for something, pages and settings are found too.
    final l = [
      for (final e in ref.watch(entriesProvider))
        if (asked.isEmpty ? e.kind == EntryKind.tool : entryFits(e, asked)) e,
    ];
    return MapPage(
      rest: SheetRest.full,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(w('All tools')),
          YfField(
            controller: _text,
            hint: w('Measure, shade, metro…'),
            icon: Ph.magnifyingGlass,
            onPage: true,
            onChanged: (_) => setState(() {}),
            trailing: asked.isEmpty
                ? null
                : YfIconButton(icon: Ph.x, label: w('Clear'), onTap: () => setState(_text.clear)),
          ),
        ],
      ),
      children: [
        if (l.isEmpty) CalmCard(w('No tool has that name.'), detail: w('Try what you want to do, in one word.')),
        LayoutBuilder(
          builder: (context, box) {
            // Large words need more room, so then there are two in a row.
            final n = (box.maxWidth / (104 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.5))).floor().clamp(
              2,
              6,
            );
            return Column(
              spacing: 8,
              children: [
                for (var i = 0; i < l.length; i += n)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        for (var j = i; j < i + n; j++)
                          Expanded(
                            child: j >= l.length
                                ? const SizedBox()
                                : YfPress(
                                    onTap: () => context.push(l[j].route),
                                    color: p.surface,
                                    radius: 20,
                                    child: Container(
                                      constraints: const BoxConstraints(minHeight: 100),
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        spacing: 12,
                                        children: [
                                          Icon(l[j].icon, size: 25, color: p.accentText),
                                          Text(
                                            w(l[j].title),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: YfType.small.copyWith(color: p.ink),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
