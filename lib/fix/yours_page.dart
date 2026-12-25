import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/fixes.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'here.dart';
import 'notes.dart';

/// Everything you changed, and what became of it.
class YourFixesPage extends ConsumerStatefulWidget {
  const YourFixesPage({super.key});
  @override
  ConsumerState<YourFixesPage> createState() => _YourFixesPageState();
}

class _YourFixesPageState extends ConsumerState<YourFixesPage> with OnMap {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final n = ref.read(notesProvider);
      await n.sendWaiting();
      await n.look();
    });
  }

  @override
  List<String> get overlays => const ['pins', 'dots'];

  @override
  void drawOnMap() => showSpots(hands, [for (final f in ref.read(fixesProvider).take(60)) f.spot]);

  static String _say(Fix f) => switch (f.what) {
    'add' => w('Added by you'),
    'gone' => w('You said it is gone'),
    'here' => w('You said it is still there'),
    'road' => w('A road that you corrected'),
    'note' => w('Your note'),
    _ => w('Corrected by you'),
  };

  @override
  Widget build(BuildContext context) {
    ref.listen(fixesProvider, (_, _) => redraw());
    final l = ref.watch(fixesProvider), a = ref.watch(amountsProvider);
    return MapPage(
      head: PageTop(w('Fix the map')),
      children: [
        YfCard.rows([
          YfRow(icon: Ph.plus, title: w('Add a missing place'), onTap: () => context.push('/fix/add')),
          YfRow(
            icon: Ph.chatText,
            title: w('Leave a note'),
            detail: w('Say in words what is wrong'),
            onTap: () => context.push('/fix/note'),
          ),
          YfRow(
            icon: Ph.pencilSimple,
            title: w('Edit it yourself'),
            detail: w('Opens openstreetmap.org at this place, with a free login'),
            onTap: () => openOut(context, Notes.editor(hands.middle)),
          ),
          YfSwitchRow(
            icon: Ph.question,
            title: w('Ask me if a place is still there'),
            detail: w('One quiet question a day, only when you stand in front of it'),
            value: ref.watch(setting(askHere)),
            onChanged: (x) => ref.read(settingsProvider.notifier).put(askHere, x),
          ),
        ]),
        if (l.isEmpty)
          CalmCard(
            w('You have not changed anything yet.'),
            icon: Ph.mapPin,
            detail: w('The map is made by people like you. One missing shop is a good start.'),
          )
        else
          YfCard.rows([
            for (final f in l.take(80))
              YfRow(
                icon: Kinds.of(f.spot.kind).icon,
                title: titleOf(f.spot),
                detail: [
                  _say(f),
                  a.day(f.when),
                  if (f.solved)
                    w('done by a mapper')
                  else if (f.note != null)
                    w('OpenStreetMap knows')
                  else if (f.waits)
                    w('waits for internet'),
                ].join(', '),
                onTap: () => context.push('/place', extra: f.spot),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (f.note case final int n)
                      YfIconButton(
                        icon: Ph.arrowSquareOut,
                        label: w('See the note'),
                        onTap: () => openOut(context, Notes.page(n)),
                      ),
                    YfIconButton(icon: Ph.trash, label: w('Take it back'), onTap: () => ref.read(fixes).drop(f)),
                  ],
                ),
              ),
          ]),
      ],
    );
  }
}
