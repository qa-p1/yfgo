import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/fixes.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import 'notes.dart';
import 'parts.dart';

enum Wrong { hours, gone, name, phone, moved, oneWay, closed, speed, words }

/// Something about a place or a road is wrong. Each choice changes exactly one fact.
class FixPage extends ConsumerStatefulWidget {
  const FixPage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<FixPage> createState() => _FixPageState();
}

class _FixPageState extends ConsumerState<FixPage> with OnMap {
  final _text = TextEditingController();
  Wrong? _what;
  String? _hours;
  Point? _to;
  bool _busy = false;

  Spot get _s => widget.spot;
  bool get _road => _s.kind == 'street';

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() => hands.mark([Pin(_to ?? _s.at, icon: _s.kind, text: _s.title)]);

  @override
  bool onMapTap(MapTap tap) {
    if (_what != Wrong.moved) return false;
    setState(() => _to = tap.at);
    redraw();
    return true;
  }

  List<(Wrong, IconData, String)> get _choices => _road
      ? [
          (Wrong.closed, Ph.barricade, w('It is closed')),
          (Wrong.oneWay, Ph.arrowUp, w('It is one way')),
          (Wrong.speed, Ph.gauge, w('Another speed limit')),
          (Wrong.name, Ph.textAa, w('Another name')),
          (Wrong.words, Ph.chatText, w('Something else')),
        ]
      : [
          (Wrong.hours, Ph.clock, w('The hours')),
          (Wrong.gone, Ph.x, w('It is gone')),
          (Wrong.name, Ph.textAa, w('The name')),
          (Wrong.phone, Ph.phone, w('Phone or website')),
          (Wrong.moved, Ph.mapPin, w('It is somewhere else')),
          (Wrong.words, Ph.chatText, w('Something else')),
        ];

  /// What changes, null while something is missing.
  (String, Map<String, String>, String)? get _fix {
    final t = _text.text.trim(), n = _s.name.isEmpty ? Kinds.of(_s.kind).id : _s.name;
    return switch (_what) {
      Wrong.hours when _hours != null => ('tags', {'opening_hours': _hours!}, 'The hours of "$n" are other ones:'),
      Wrong.gone => ('gone', const {}, '"$n" does not exist here any more.${t.isEmpty ? '' : ' $t'}'),
      Wrong.name when t.isNotEmpty && t != _s.name => ('tags', {'name': t}, '"$n" has another name now:'),
      Wrong.phone when t.contains(RegExp(r'\d{5}')) && !t.contains('.') => ('tags', {'phone': t}, 'Phone of "$n":'),
      Wrong.phone when RegExp(r'^\S+\.\S{2,}$').hasMatch(t) => (
        'tags',
        {'website': t.contains('://') ? t : 'https://$t'},
        'Website of "$n":',
      ),
      Wrong.moved when _to != null => (
        'tags',
        {'lon': _to!.$1.toStringAsFixed(6), 'lat': _to!.$2.toStringAsFixed(6)},
        '"$n" is not here but at ${_to!.$2.toStringAsFixed(6)}, ${_to!.$1.toStringAsFixed(6)}.',
      ),
      Wrong.closed => ('road', const {'access': 'no'}, 'The road "$n" is closed here.${t.isEmpty ? '' : ' $t'}'),
      Wrong.oneWay when t.isNotEmpty => ('road', const {'oneway': 'yes'}, 'The road "$n" is one way here, towards: $t'),
      Wrong.speed when (int.tryParse(t) ?? 0) > 4 => ('road', {'maxspeed': t}, 'Speed limit of "$n" here:'),
      Wrong.words when t.length > 5 => ('note', const {}, 'About "$n": $t'),
      _ => null,
    };
  }

  Future<void> _keep() async {
    final (what, tags, words) = _fix!;
    final tell = ref.read(settingsProvider.notifier).get(forEverybody), me = ref.read(meProvider).at;
    final all = ref.read(fixes), notes = ref.read(notesProvider);
    setState(() => _busy = true);
    final f = await all.keep(
      what,
      _s,
      tags: tags,
      text: tell ? noteText(words, tags: tags, there: me != null && metresBetween(me, _s.at) < 120) : '',
    );
    final bad = tell ? await notes.send(f) : null;
    if (!mounted) return;
    showYfToast(
      context,
      !tell
          ? w('Changed on your map.')
          : bad == null
          ? w('Thank you. OpenStreetMap knows now.')
          : w('Kept. OpenStreetMap hears of it when there is internet.'),
    );
    leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, x = _what;
    final hint = switch (x) {
      Wrong.name => w('Its name now'),
      Wrong.phone => w('Phone number or website'),
      Wrong.oneWay => w('Towards which street or place?'),
      Wrong.speed => w('Speed on the sign, a number'),
      Wrong.words => w('What is wrong here?'),
      Wrong.closed => w('Since when, and why? You can leave it empty'),
      Wrong.gone => w('What is there now? You can leave it empty'),
      _ => null,
    };
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Fix something')),
          Text(titleOf(_s), style: YfType.strong.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: x == null
          ? null
          : YfPrimaryButton(
              label: w('Change it'),
              icon: Ph.check,
              busy: _busy,
              onTap: _fix == null || _busy ? null : _keep,
            ),
      children: [
        if (x == null)
          YfCard.rows([
            for (final (what, icon, title) in _choices)
              YfRow(icon: icon, title: title, onTap: () => setState(() => _what = what)),
          ])
        else ...[
          YfCard.rows([
            for (final (what, icon, title) in _choices)
              if (what == x)
                YfRow(
                  icon: icon,
                  title: title,
                  detail: w('Tap to choose something else'),
                  onTap: () => setState(() {
                    _what = null;
                    _text.clear();
                  }),
                ),
          ]),
          if (x == Wrong.hours)
            HoursField(at: _s.at, start: _s.about?.hours ?? '', onHours: (h) => setState(() => _hours = h)),
          if (x == Wrong.moved)
            Text(
              _to == null ? w('Tap the map where it really is.') : w('Tap again if it is not right yet.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
          if (hint != null)
            YfField(
              controller: _text,
              hint: hint,
              lines: x == Wrong.words ? 4 : 1,
              keyboard: x == Wrong.speed ? TextInputType.number : null,
              onChanged: (_) => setState(() {}),
            ),
          const ForEverybody(),
        ],
      ],
    );
  }
}
