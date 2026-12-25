import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/fixes.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import 'notes.dart';

/// Words at a point of the map for the people who draw it.
class NotePage extends ConsumerStatefulWidget {
  const NotePage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<NotePage> createState() => _NotePageState();
}

class _NotePageState extends ConsumerState<NotePage> with OnMap {
  final _text = TextEditingController();
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) hands.fly(_at, zoom: 17);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() => hands.mark([Pin(_at, icon: 'here')]);

  @override
  bool onMapTap(MapTap tap) {
    setState(() => _at = tap.at);
    redraw();
    return true;
  }

  Future<void> _send() async {
    final all = ref.read(fixes), notes = ref.read(notesProvider), me = ref.read(meProvider).at;
    setState(() => _busy = true);
    final f = await all.keep(
      'note',
      Spot(at: _at, name: w('Your note'), source: 'you'),
      text: noteText(_text.text.trim(), there: me != null && metresBetween(me, _at) < 120),
    );
    final bad = await notes.send(f);
    if (!mounted) return;
    showYfToast(
      context,
      bad == null
          ? w('Thank you. OpenStreetMap knows now.')
          : w('Kept. OpenStreetMap hears of it when there is internet.'),
    );
    leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Leave a note')),
          Text(w('Tap the map where it is.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Send it to OpenStreetMap'),
        icon: Ph.paperPlaneTilt,
        busy: _busy,
        onTap: _busy || _text.text.trim().length < 6 ? null : _send,
      ),
      children: [
        YfField(
          controller: _text,
          hint: w('What is wrong here, or what is missing?'),
          lines: 5,
          onChanged: (_) => setState(() {}),
        ),
        Text(
          w('Everybody can read it, so leave out names and numbers of people. No login, and your name is not sent.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
