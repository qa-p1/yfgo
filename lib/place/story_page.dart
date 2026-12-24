import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/net/client.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'cards.dart';
import 'wiki.dart';

final articleProvider = FutureProvider.autoDispose.family<String, (String, String)>(
  (ref, a) => Wiki(ref.watch(clientProvider)).article(a.$1, a.$2),
);

/// The whole article, as text to read or to hear.
class StoryPage extends ConsumerWidget {
  const StoryPage({super.key, required this.story});
  final Story story;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(articleProvider((story.language, story.title))), p = context.yf;
    final text = a.value ?? story.text;
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(story.title),
      children: [
        Row(
          children: [ReadAloud(text: text.length > 3900 ? story.text : text, language: story.language)],
        ),
        for (final part in text.split(RegExp(r'\n+')))
          if (RegExp(r'^=+\s*(.*?)\s*=+$').firstMatch(part) case final m?)
            YfSection(m[1]!)
          else if (part.trim().isNotEmpty)
            SelectableText(part.trim(), style: YfType.body.copyWith(color: p.ink)),
        if (a.isLoading) const RowsComing(rows: 3),
        if (a.hasError)
          PlainRow.underText(
            context,
            a.error is OnlyOffline
                ? w('This is what is saved. The whole article needs the internet, and "Only offline" is on.')
                : w('This is what is saved. The whole article needs the internet.'),
            lines: 3,
          ),
        PlainRow(
          lead: const YfBadge(Ph.info),
          title: PlainRow.titleText(context, w('Wikipedia, CC BY-SA 4.0')),
          under: PlainRow.underText(context, w('Written by many people')),
          onTap: story.link.isEmpty
              ? null
              : () => launchUrl(Uri.parse(story.link), mode: LaunchMode.externalApplication).ignore(),
        ),
      ],
    );
  }
}
