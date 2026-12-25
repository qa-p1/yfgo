import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/fixes.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import 'notes.dart';
import 'parts.dart';

/// A place that is missing: where, what, name. It is on your own map at once, and OpenStreetMap is told if you want that.
class AddPage extends ConsumerStatefulWidget {
  const AddPage({super.key, this.spot, this.name = ''});
  final Spot? spot;
  final String name;
  @override
  ConsumerState<AddPage> createState() => _AddPageState();
}

class _AddPageState extends ConsumerState<AddPage> with OnMap {
  late final _name = TextEditingController(text: widget.name);
  final _find = TextEditingController(), _phone = TextEditingController();
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  String? _kind, _hours;
  bool _more = false, _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) hands.fly(_at, zoom: 17.5);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _find.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() => hands.mark([Pin(_at, icon: _kind ?? 'here', text: _name.text.trim())]);

  @override
  bool onMapTap(MapTap tap) {
    setState(() => _at = tap.at);
    redraw();
    return true;
  }

  List<Kind> get _kinds {
    final q = _find.text.trim().toLowerCase();
    if (q.isEmpty) return [for (final id in usualKinds) Kinds.of(id)];
    bool fits(Kind k) => [
      k.title,
      for (final l in k.words.values)
        if (l is List) ...l,
    ].any((x) => '$x'.toLowerCase().startsWith(q));
    return Kinds.all.where((k) => k.osm.isNotEmpty && k.group != 'area' && fits(k)).take(14).toList();
  }

  Future<void> _keep() async {
    final kind = Kinds.of(_kind!),
        name = _name.text.trim(),
        tell = ref.read(settingsProvider.notifier).get(forEverybody);
    final own = ref.read(yourPlaces), all = ref.read(fixes), notes = ref.read(notesProvider);
    setState(() => _busy = true);
    final tags = {
      if (name.isNotEmpty) 'name': name,
      'opening_hours': ?_hours,
      if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
    };
    final spot = Spot(
      at: _at,
      name: name.isEmpty ? kind.title : name,
      kind: kind.id,
      note: [
        if (_hours != null) w('Hours: {hours}', {'hours': _hours!}),
        if (tags['phone'] case final String n) n,
      ].join('\n'),
      source: 'you',
    );
    final me = ref.read(meProvider).at;
    await own.set(spot, {'saved': true, if (spot.note.isNotEmpty) 'note': spot.note});
    final f = await all.keep(
      'add',
      spot,
      tags: tags,
      text: tell
          ? noteText(
              'Missing place: ${kind.osm.isEmpty ? kind.id : kind.osm.first}',
              tags: tags,
              there: me != null && metresBetween(me, _at) < 120,
            )
          : '',
    );
    final bad = tell ? await notes.send(f) : null;
    if (!mounted) return;
    showYfToast(
      context,
      !tell
          ? w('It is on your map.')
          : bad == null
          ? w('It is on your map, and OpenStreetMap knows.')
          : w('It is on your map. OpenStreetMap hears of it when there is internet.'),
    );
    context.pushReplacement('/place', extra: spot);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, k = _kind == null ? null : Kinds.of(_kind!);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Add a missing place')),
          Text(w('Tap the map where it is.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Add it'),
        icon: Ph.plus,
        busy: _busy,
        // A shop without a name helps nobody. Toilets and water have none.
        onTap: k == null || _busy || (_name.text.trim().isEmpty && !nameless.contains(k.group)) ? null : _keep,
      ),
      children: [
        YfField(
          controller: _name,
          hint: w('Its name, as it is on the sign'),
          icon: Ph.textAa,
          onChanged: (_) {
            setState(() {});
            redraw();
          },
        ),
        if (k == null) ...[
          YfField(
            controller: _find,
            hint: w('What is it?'),
            icon: Ph.magnifyingGlass,
            onChanged: (_) => setState(() {}),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final x in _kinds)
                MapChip(
                  icon: x.icon,
                  label: x.title,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    setState(() => _kind = x.id);
                    redraw();
                  },
                ),
            ],
          ),
          if (_kinds.isEmpty)
            Text(
              w('No kind has this name. Try a simpler word, such as shop.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
        ] else
          YfCard.rows([
            YfRow(
              icon: k.icon,
              title: k.title,
              detail: w('Tap to choose another kind'),
              onTap: () => setState(() => _kind = null),
            ),
          ]),
        if (k != null && !_more)
          YfQuietButton(
            label: w('Add hours and phone'),
            icon: Ph.clock,
            onPage: true,
            onTap: () => setState(() => _more = true),
          ),
        if (_more) ...[
          HoursField(at: _at, onHours: (h) => _hours = h),
          YfField(controller: _phone, hint: w('Phone number'), icon: Ph.phone, keyboard: TextInputType.phone),
        ],
        const ForEverybody(),
      ],
    );
  }
}

/// Groups of kinds in which a thing without a name is worth a dot.
const nameless = {'move', 'nature', 'money', 'help', 'park'};
