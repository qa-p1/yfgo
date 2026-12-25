import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/files.dart';
import '../core/errors.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/style.dart' show hex;
import '../map/ui/place_row.dart';
import '../world/files.dart';
import 'sketch.dart';

/// Draws lines, areas and words on the map. They stay there as a layer of their own.
class SketchPage extends ConsumerStatefulWidget {
  const SketchPage({super.key});
  @override
  ConsumerState<SketchPage> createState() => _SketchPageState();
}

class _SketchPageState extends ConsumerState<SketchPage> with OnMap {
  final _text = TextEditingController();
  SketchWhat _what = SketchWhat.line;
  YfSwatch _colour = YfSwatch.brick;
  bool _draws = true;
  final _mine = <String>[];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['lines'];
  @override
  void drawOnMap() => hands.put('lines', collection(const []));

  void _moves(List<Point> l) => hands.put(
    'lines',
    collection([
      if (l.length > 1) lineOf(l, {'c': hex(_colour.color), 'w': 4.5}),
    ]),
  );

  Future<void> _done(List<Point> l) async {
    redraw();
    if (l.length < (_what == SketchWhat.area ? 3 : 2)) return;
    final id = await ref.read(sketchBook).keep(Sketch(what: _what, line: l, colour: _colour, text: _text.text.trim()));
    _mine.add(id);
    if (!mounted) return;
    _text.clear();
    setState(() {});
  }

  @override
  bool onMapTap(MapTap tap) {
    if (_what != SketchWhat.words) return false;
    final t = _text.text.trim();
    if (t.isEmpty) {
      showYfToast(context, w('Write the words first, then tap where they go.'));
      return true;
    }
    ref.read(sketchBook).keep(Sketch(what: _what, line: [tap.at], colour: _colour, text: t)).then(_mine.add).ignore();
    _text.clear();
    FocusScope.of(context).unfocus();
    return true;
  }

  double _long(Sketch s) {
    var m = 0.0;
    final l = s.what == SketchWhat.area ? [...s.line, s.line.first] : s.line;
    for (var i = 1; i < l.length; i++) {
      m += metresBetween(l[i - 1], l[i]);
    }
    return m;
  }

  Future<void> _file(YfFileForm form) async {
    final all = ref.read(sketchesProvider);
    try {
      YfTrackStep step(Point p) => YfTrackStep(lon: p.$1, lat: p.$2, when: 0, heart: 0, cadence: 0, power: 0);
      final layer = await YfLayer.make(
        name: w('Your drawings'),
        marks: [
          for (final s in all)
            if (s.what == SketchWhat.words)
              YfMark(
                lon: s.line.first.$1,
                lat: s.line.first.$2,
                name: s.text,
                text: '',
                color: hex(s.colour.color),
                sign: '',
                link: '',
              ),
        ],
        lines: [
          for (final s in all)
            if (s.what != SketchWhat.words)
              YfFileLine(
                name: s.text,
                text: '',
                color: hex(s.colour.color),
                isPlan: true,
                parts: [
                  [for (final p in s.line) step(p), if (s.what == SketchWhat.area) step(s.line.first)],
                ],
              ),
        ],
      );
      await shareFile(fileName(w('Your drawings'), form), await layer.write(form: form));
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, all = ref.watch(sketchesProvider), a = ref.watch(amountsProvider);
    final finger = _draws && _what != SketchWhat.words;
    return MapPage(
      onMap: finger ? FingerLine(key: ValueKey(_what), map: hands, onMove: _moves, onLine: _done) : null,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(
            w('Draw on the map'),
            actions: [
              if (_mine.isNotEmpty)
                YfIconButton(
                  icon: Ph.arrowCounterClockwise,
                  label: w('Take the last one back'),
                  onTap: () {
                    ref.read(sketchBook).drop(_mine.removeLast());
                    setState(() {});
                  },
                ),
            ],
          ),
          YfSegmented<SketchWhat>(
            values: SketchWhat.values,
            labels: [w('Lines'), w('Areas'), w('Words')],
            value: _what,
            onChanged: (x) => setState(() => _what = x),
          ),
        ],
      ),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in YfSwatch.values)
              Semantics(
                selected: s == _colour,
                child: YfPress(
                  onTap: () => setState(() => _colour = s),
                  label: w(s.name),
                  radius: YfRadii.pill,
                  child: SizedBox.square(
                    dimension: YfSize.minTap,
                    child: Center(
                      child: AnimatedContainer(
                        duration: YfMotion.quick,
                        width: s == _colour ? 36 : 26,
                        height: s == _colour ? 36 : 26,
                        decoration: BoxDecoration(
                          color: s.color,
                          shape: BoxShape.circle,
                          border: Border.all(color: s == _colour ? p.ink : p.line, width: s == _colour ? 3 : 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        YfField(
          controller: _text,
          hint: _what == SketchWhat.words ? w('Words, then tap where they go') : w('A name for the next one'),
          icon: Ph.textAa,
        ),
        if (_what != SketchWhat.words)
          YfCard.rows([
            YfSwitchRow(
              icon: Ph.handPointing,
              title: w('One finger draws'),
              detail: w('Two fingers move the map. Off: one finger moves it.'),
              value: _draws,
              onChanged: (v) => setState(() => _draws = v),
            ),
          ]),
        if (all.isEmpty)
          Text(
            w('What you draw stays on the map until you take it away. “Your drawings” in the layers hides it.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          )
        else ...[
          YfSection(w('Drawn'), note: '${all.length}'),
          RowsCard([
            for (final s in all.reversed.take(200))
              PlainRow(
                lead: SizedBox.square(
                  dimension: 38,
                  child: Center(
                    child: Icon(switch (s.what) {
                      SketchWhat.line => PhFill.scribble,
                      SketchWhat.area => PhFill.polygon,
                      SketchWhat.words => PhFill.textAa,
                    }, color: s.colour.color),
                  ),
                ),
                title: PlainRow.titleText(
                  context,
                  s.text.isNotEmpty ? s.text : (s.what == SketchWhat.area ? w('An area') : w('A line')),
                ),
                under: s.what == SketchWhat.words ? null : PlainRow.underText(context, a.way(_long(s))),
                onTap: () => hands.fit(s.line),
                trailing: YfIconButton(
                  icon: Ph.trash,
                  label: w('Take it away'),
                  onTap: () => ref.read(sketchBook).drop(s.id),
                ),
              ),
          ]),
          Row(
            spacing: 8,
            children: [
              for (final (form, name) in const [(YfFileForm.geoJson, 'GeoJSON'), (YfFileForm.kml, 'KML')])
                Expanded(
                  child: YfQuietButton(
                    label: w('Send as {form}', {'form': name}),
                    onPage: true,
                    onTap: () => _file(form),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
