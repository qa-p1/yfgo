import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/files.dart';
import '../core/bridge/api/route.dart';
import '../core/db/db.dart' as db show Row;
import '../core/db/db.dart' hide Row;
import '../core/errors.dart';
import '../core/leave.dart';
import '../core/lines.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/climb_painter.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../world/film.dart';
import '../world/files.dart';
import '../world/regions.dart';
import 'record.dart';
import 'record_page.dart';

/// A ride that was kept: its way, its sums, each kilometre, and the file for another app.
class KeptPage extends ConsumerStatefulWidget {
  const KeptPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends ConsumerState<KeptPage> with OnMap, Once {
  final _name = TextEditingController(), _latest = Latest();
  db.Row? _row;
  List<Point> _line = const [];
  List<YfTrackStep> _steps = const [];
  double? _at;
  bool _busy = false, _gone = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _name.dispose();
    _latest.stop();
    super.dispose();
  }

  File? get _file {
    final f = _row?['file'] as String? ?? '';
    return f.isEmpty ? null : File('${Record.tracks.path}/$f');
  }

  Future<void> _read() async {
    final r = await ref.read(dbProvider).one(Table.tracks, widget.id);
    if (!mounted) return;
    if (r == null || r.gone) return setState(() => _gone = true);
    setState(() {
      _row = r;
      _name.text = '${r['name']}';
      _line = unpackLine('${r['line']}');
    });
    redraw();
    final f = _file;
    if (f == null || !f.existsSync()) return;
    try {
      final l = await YfLayer.open(path: f.path, name: '${r['name']}');
      final parts = await l.steps(line: 0);
      if (mounted) setState(() => _steps = [for (final p in parts) ...p]);
    } on YfError catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
  }

  @override
  List<String> get overlays => const ['route', 'dots'];

  @override
  void drawOnMap() {
    if (_line.length < 2) return;
    hands
      ..put('route', collection([lineOf(_line)]))
      ..fit(_line);
  }

  void _rename(String t) {
    final r = _row;
    if (r == null || t.trim().isEmpty) return;
    ref
        .read(dbProvider)
        .put(Table.tracks, {...r.body, 'name': t.trim()}, id: r.id, lon: r.lon, lat: r.lat, undo: false);
  }

  Future<void> _send(YfFileForm form) async {
    setState(() => _busy = true);
    try {
      final name = _name.text.trim().isEmpty ? w('Ride') : _name.text.trim(), f = _file;
      final layer = f != null && f.existsSync()
          ? await YfLayer.open(path: f.path, name: name)
          : await Record.layerOf(name, [
              [for (final p in _line) Sample(p, 0)],
            ]);
      final bytes = await layer.write(form: form), as = fileName(name, form);
      if (Platform.isAndroid || Platform.isIOS) {
        await shareFile(as, bytes);
      } else if (await saveFile(as, bytes) && mounted) {
        showYfToast(context, w('Saved.'));
      }
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _again() async {
    setState(() => _busy = true);
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      if (!mounted) return;
      if (roads == null || ref.read(regionsProvider).isEmpty) {
        throw AppFailure('no-streets', w('Save this region first. The line is laid on its streets.'));
      }
      final way = await _latest(
        (stop) => roads.shaped(
          line: [
            for (final p in _line) ...[p.$1, p.$2],
          ],
          by: _row?['by'] == 'walk' ? YfBy.walk : YfBy.bike,
          stop: stop,
        ),
      );
      if (mounted) Directions.show(context, way, title: _name.text);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) showYfToast(context, e.say);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove() => once(() async {
    final data = ref.read(dbProvider), r = _row!;
    await data.remove(Table.tracks, r.id);
    if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
    showYfToast(
      context,
      w('Removed.'),
      action: w('Undo'),
      onAction: () => data.put(Table.tracks, r.body, id: r.id, lon: r.lon, lat: r.lat, undo: false),
    );
    leave(context);
  });

  void _slide(double v) {
    setState(() => _at = v);
    final s = _steps[(v * (_steps.length - 1)).round()];
    hands.put(
      'dots',
      collection([
        pointAt((s.lon, s.lat), {'r': 9}),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), r = _row;
    if (r == null) {
      return MapPage(
        head: PageTop(w('Recording')),
        children: [
          if (_gone) Text(w('This recording is not here any more.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      );
    }
    double n(String k) => (r[k] as num?)?.toDouble() ?? 0;
    final splits = [...?(r['splits'] as List?)?.cast<num>().map((x) => x.toInt())];
    final heights = [for (final s in _steps) ?s.height], hearts = [for (final s in _steps) s.heart];
    List<double> thin(List<num> l) {
      final step = math.max(1, l.length ~/ 160);
      return [for (var i = 0; i < l.length; i += step) l[i].toDouble()];
    }

    final here = _at == null || _steps.isEmpty ? null : _steps[(_at! * (_steps.length - 1)).round()];
    return MapPage(
      head: PageTop(
        m.day(n('when').toInt()),
        actions: [
          if (_line.length > 1)
            YfIconButton(
              icon: Ph.filmStrip,
              label: w('Watch it'),
              onTap: () => context.push(
                '/film',
                extra: Film(_name.text.isEmpty ? w('Recording') : _name.text, [Chapter(_name.text, _line, const [])]),
              ),
            ),
          YfIconButton(icon: Ph.trash, label: w('Remove this recording'), onTap: _remove),
        ],
      ),
      children: [
        YfField(controller: _name, onPage: true, icon: Ph.pencilSimple, hint: w('Name'), onChanged: _rename),
        Wrap(
          spacing: 26,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Fact(m.way(n('metres')), w('in all'), large: true),
            if (n('seconds') > 0) Fact(clockOf(n('seconds').toInt()), w('moving'), large: true),
            if (n('seconds') > 0)
              Fact('${m.speed(n('metres') / n('seconds'))} ${m.speedWord}', w('on average'), large: true),
            if (n('fastest') > 0) Fact('${m.speed(n('fastest'))} ${m.speedWord}', w('at most')),
            Fact(m.height(n('climb')), w('up')),
            if (r['heart'] != null) Fact('${r['heart']}', w('beats, on average')),
            if (r['power'] != null) Fact('${r['power']} W', w('on average')),
          ],
        ),
        if (heights.length > 3)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Text(
                  here == null
                      ? w('Slide along it')
                      : [
                          m.hour(here.when),
                          if (here.height != null) m.height(here.height!),
                          if (here.heart > 0) w('{n} beats', {'n': here.heart}),
                          if (here.power > 0) '${here.power} W',
                        ].join(', '),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
                SizedBox(
                  height: 72,
                  child: CustomPaint(
                    painter: ClimbPainter(thin(heights), line: p.accent, dot: p.surface, at: _at),
                    child: const SizedBox.expand(),
                  ),
                ),
                Slider(value: _at ?? 0, onChanged: _slide, semanticFormatterCallback: (v) => '${(v * 100).round()}%'),
              ],
            ),
          ),
        if (hearts.any((x) => x > 0)) ...[
          YfSection(w('Heart rate')),
          YfCard(
            child: SizedBox(
              height: 72,
              child: CustomPaint(
                painter: ClimbPainter(
                  thin([
                    for (final x in hearts)
                      if (x > 0) x,
                  ]),
                  line: p.warn,
                  dot: p.surface,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
        if (splits.isNotEmpty) ...[
          YfSection(m.miles ? w('Each mile') : w('Each kilometre')),
          Splits(splits, amounts: m),
        ],
        YfCard.rows([YfRow(icon: Ph.path, title: w('Go this way again'), onTap: _busy ? null : _again)]),
        YfSection(w('Send it')),
        YfCard.rows([
          for (final (f, name, about) in fileForms)
            if (const {YfFileForm.gpx, YfFileForm.fit, YfFileForm.tcx}.contains(f))
              YfRow(icon: Ph.export, title: name, detail: w(about), onTap: _busy ? null : () => _send(f)),
        ]),
      ],
    );
  }
}
