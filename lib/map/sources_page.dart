import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/net/sources.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import 'ui/place_row.dart';

/// Everybody whose work is in the map, with what it is, how it may be used and where it comes from.
class SourcesPage extends StatelessWidget {
  const SourcesPage({super.key});

  @override
  Widget build(BuildContext context) {
    Widget row(Source s) => YfRow(
      icon: s.offline ? Ph.stack : Ph.globe,
      title: s.name,
      detail: [
        if (s.what.isNotEmpty) w(s.what),
        if (s.licence.isNotEmpty) s.licence,
        if (s.credit.isNotEmpty && s.credit != s.name) s.credit,
      ].join('\n'),
      onTap: s.link.isEmpty ? null : () => launchUrl(Uri.parse(s.link), mode: LaunchMode.externalApplication).ignore(),
    );
    return MapPage(
      rest: SheetRest.full,
      head: PageTop(w('Who made this map')),
      children: [
        CalmCard(
          w('Millions of people drew this map for everyone, on OpenStreetMap. You can help, too.'),
          icon: Ph.usersThree,
        ),
        YfSection(w('In the maps you save')),
        RowsCard([
          for (final s in Sources.all)
            if (s.offline) row(s),
        ]),
        YfSection(w('Asked only when you use it')),
        RowsCard([
          for (final s in Sources.all)
            if (!s.offline) row(s),
        ]),
      ],
    );
  }
}
