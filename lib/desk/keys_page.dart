import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import 'desk.dart';

/// All keys, for a computer or a tablet with a keyboard.
class KeysPage extends StatelessWidget {
  const KeysPage({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return MapPage(
      head: PageTop(w('Keys')),
      children: [
        RowsCard([
          for (final (key, what) in keyList())
            PlainRow(
              lead: const SizedBox.shrink(),
              title: PlainRow.titleText(context, w(what)),
              trailing: DecoratedBox(
                decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(9)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Text(key, style: YfType.strong.copyWith(color: p.ink)),
                ),
              ),
            ),
        ]),
        Text(
          w('Drop files on the window: ways, places, photos, or a table with addresses.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
