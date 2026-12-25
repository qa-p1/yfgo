import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

/// The language of the pages. What the names on the map say is in "How the map looks".
class LanguagePage extends ConsumerWidget {
  const LanguagePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, now = ref.watch(setting(languageSetting));
    final device = PlatformDispatcher.instance.locale.languageCode;
    void use(String code) {
      ref.read(settingsProvider.notifier).put(languageSetting, code);
      Words.use(code == 'system' ? device : code);
    }

    Widget row(String code, String title, [String? under]) => Semantics(
      selected: now == code,
      child: PlainRow(
        lead: SizedBox(
          width: 40,
          child: Center(
            child: Text(
              code == 'system' ? '' : code.toUpperCase(),
              style: YfType.numberSmall.copyWith(color: p.inkSoft),
            ),
          ),
        ),
        title: PlainRow.titleText(context, title),
        under: under == null ? null : PlainRow.underText(context, under),
        trailing: now == code ? Icon(PhBold.check, size: 18, color: p.accentText) : const SizedBox.shrink(),
        onTap: () => use(code),
      ),
    );
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Language')),
      children: [
        RowsCard([row('system', w('As my device has it'), Words.languages[device] ?? Words.languages['en'])]),
        if (Words.language != 'en')
          CalmCard(w('The main pages, the map and the voice speak it. Small print is in English.'), icon: Ph.translate),
        RowsCard([for (final e in Words.languages.entries) row(e.key, e.value)]),
      ],
    );
  }
}
