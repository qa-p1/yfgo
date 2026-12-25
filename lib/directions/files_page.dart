import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/files.dart';
import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/db/db.dart' show Table, dbProvider;
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/lines.dart';
import '../core/link/sent.dart';
import '../core/open.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../place/place.dart';
import '../world/files.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'directions.dart';
import 'directions_page.dart';

/// Sends the way, or saves it as a file. And opens files of others.
class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key, this.way, this.name = '', this.stops = const [], this.to});
  final Way? way;
  final String name;

  /// The trip that the way belongs to, for the other devices. A drawn way has none.
  final List<Spot> stops;
  final Spot? to;
  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  bool _busy = false;

  Future<void> _do(YfFileForm form, {required bool share}) async {
    setState(() => _busy = true);
    try {
      final bytes = await wayFile(widget.way!, widget.name, form), name = fileName(widget.name, form);
      if (share) {
        await shareFile(name, bytes);
      } else if (await saveFile(name, bytes) && mounted) {
        showYfToast(context, w('{name} is saved.', {'name': name}));
      }
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  /// A link with both ends that every map app and browser opens.
  Future<void> _link() async {
    final l = widget.way!.line, a = l.first, b = l.last;
    final by = switch (widget.way!.travel) {
      Travel.walk => 'fossgis_osrm_foot',
      Travel.bike => 'fossgis_osrm_bike',
      _ => 'fossgis_osrm_car',
    };
    String p(Point x) => '${x.$2.toStringAsFixed(5)},${x.$1.toStringAsFixed(5)}';
    final link = 'https://www.openstreetmap.org/directions?engine=$by&route=${p(a)};${p(b)}';
    await sendOut(context, text: '${widget.name}\n$link');
  }

  Future<void> _open() async {
    final f = await fromDevice(context, chooseFile);
    if (f != null && mounted) context.push('/file', extra: f);
  }

  @override
  Widget build(BuildContext context) {
    final way = widget.way, m = ref.watch(amountsProvider), p = context.yf;
    return MapPage(
      head: PageTop(way == null ? w('Files') : w('Send or save')),
      children: [
        if (way != null) ...[
          Text(
            '${widget.name}, ${m.way(way.metres)}, ${m.time(way.seconds)}',
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          YfCard.rows([
            YfRow(
              icon: Ph.linkSimple,
              title: w('Send a link'),
              detail: w('It opens in any browser, without yfgo'),
              onTap: _link,
            ),
            YfRow(
              icon: Ph.paperPlaneTilt,
              title: w('Send the line'),
              detail: w('As a GPX file, bends and all'),
              onTap: _busy ? null : () => _do(YfFileForm.gpx, share: true),
            ),
            if (widget.to case final to?)
              YfRow(
                icon: Ph.devices,
                title: w('To your other devices'),
                detail: w('It waits there on the start page'),
                onTap: () {
                  if (!ref.read(sending).ready) return context.push('/devices').ignore();
                  final by = switch (way.travel) {
                    Travel.walk => YfBy.walk,
                    Travel.bike => YfBy.bike,
                    _ => YfBy.car,
                  };
                  ref.read(sending).send(to, stops: widget.stops, by: by.name);
                  showYfToast(context, w('Sent. It is on the start page there.'));
                },
              ),
          ]),
          YfSection(w('Save as a file')),
          YfCard.rows([
            for (final (form, name, about) in fileForms)
              YfRow(
                icon: Ph.fileArrowDown,
                title: name,
                detail: w(about),
                onTap: _busy ? null : () => _do(form, share: false),
              ),
          ]),
        ],
        YfCard(
          child: YfRow(
            icon: Ph.folderOpen,
            title: w('Open a file'),
            detail: 'GPX, KML, KMZ, GeoJSON, TCX, FIT',
            onTap: _open,
          ),
        ),
      ],
    );
  }
}

/// What a file of another app holds: its lines and marks on the map.
class FilePage extends ConsumerStatefulWidget {
  const FilePage({super.key, required this.file});
  final OpenedFile file;
  @override
  ConsumerState<FilePage> createState() => _FilePageState();
}

class _FilePageState extends ConsumerState<FilePage> with OnMap {
  ({List<List<Point>> lines, List<(Point, String)> marks})? _parts;

  @override
  List<String> get overlays => const ['lines', 'pins'];

  @override
  void drawOnMap() {
    final parts = _parts;
    if (parts == null) return;
    hands
      ..put(
        'lines',
        collection([
          for (final x in parts.lines)
            if (x.length > 1) lineOf(x, {'w': 5}),
        ]),
      )
      ..mark([for (final (i, x) in _marks.take(400).indexed) Pin((x.lon, x.lat), id: 'mark $i')])
      ..fit([for (final x in parts.lines) ...x, for (final x in _marks) (x.lon, x.lat)]);
  }

  YfLayer? _layer;
  List<YfLineAbout> _lines = const [];
  List<YfMark> _marks = const [];
  AppFailure? _failure;
  bool _busy = false;
  final _latest = Latest();

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  Future<void> _read() async {
    try {
      final l = await YfLayer.open(path: widget.file.path, name: widget.file.name);
      final lines = await l.lines(), marks = await l.marks();
      if (lines.isEmpty && marks.isEmpty) throw AppFailure('nothing', w('There is nothing for a map in this file.'));
      // 4 m less detail is not seen, and a file with a million points still draws at once.
      final parts = partsOf(await l.forMap(off: 4));
      if (!mounted) return;
      setState(() {
        _layer = l;
        _lines = lines;
        _marks = marks;
        _parts = parts;
      });
      redraw();
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  Future<List<Point>> _line(int i) async => [
    for (final part in await _layer!.steps(line: i))
      for (final s in part) (s.lon, s.lat),
  ];

  /// Lays the line on the streets, so that guidance can tell the turns.
  Future<void> _follow(int i) async {
    setState(() => _busy = true);
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      if (!mounted) return;
      if (roads == null || ref.read(regionsProvider).isEmpty) {
        throw AppFailure('no-streets', w('Save this region first. The line is laid on its streets.'));
      }
      final line = await _line(i);
      if (!mounted) return;
      final by = ref.read(settingsProvider.notifier).get(followBy);
      final way = await _latest(
        (stop) => roads.shaped(
          line: [
            for (final p in line) ...[p.$1, p.$2],
          ],
          by: YfBy.values.asNameMap()[by] ?? YfBy.walk,
          stop: stop,
        ),
      );
      if (mounted) Directions.show(context, way, title: _lines[i].name.isEmpty ? _layer!.name() : _lines[i].name);
    } on AppFailure catch (e) {
      if (mounted && !e.stopped) showYfToast(context, e.say);
    } on YfError catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _keep(int i) async {
    final a = _lines[i], line = await _line(i);
    if (line.isEmpty) return;
    await ref
        .read(dbProvider)
        .put(
          Table.tracks,
          {
            'name': a.name.isEmpty ? _layer!.name() : a.name,
            'when': a.from > 0 ? a.from : Clock.unix,
            'metres': a.metres,
            'seconds': a.moving,
            'climb': a.up,
            'by': 'file',
            'line': packLine(line),
          },
          lon: line.first.$1,
          lat: line.first.$2,
        );
    if (mounted) showYfToast(context, w('Kept with your recordings.'));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), by = ref.watch(setting(followBy));
    return MapPage(
      head: PageTop(_layer?.name() ?? widget.file.name),
      children: [
        if (_failure case final f?)
          FailureCard(f)
        else if (_layer == null)
          Text(w('Reading the file'), style: YfType.body.copyWith(color: p.inkSoft))
        else ...[
          if (_lines.isNotEmpty)
            YfSegmented<String>(
              values: const ['walk', 'bike', 'car'],
              labels: [w('Walk'), w('Cycle'), w('Drive')],
              value: by,
              onChanged: (v) => ref.read(settingsProvider.notifier).put(followBy, v),
            ),
          for (final (i, l) in _lines.take(30).indexed)
            YfCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  YfRow(
                    icon: l.isPlan ? Ph.path : Ph.footprints,
                    title: l.name.isEmpty ? _layer!.name() : l.name,
                    detail: [
                      m.way(l.metres),
                      if (l.up >= 1) w('{height} up', {'height': m.height(l.up)}),
                      if (l.moving > 0) m.time(l.moving.toDouble()),
                    ].join(', '),
                  ),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: YfQuietButton(
                          label: w('Follow it'),
                          icon: Ph.navigationArrow,
                          onTap: _busy ? null : () => _follow(i),
                        ),
                      ),
                      Expanded(
                        child: YfQuietButton(label: w('Keep it'), icon: Ph.bookmarkSimple, onTap: () => _keep(i)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (_marks.isNotEmpty) ...[
            YfSection(w('Places'), note: '${_marks.length}'),
            if (hasPage(ref, '/import'))
              YfQuietButton(
                label: w('Keep these places'),
                icon: Ph.bookmarkSimple,
                onPage: true,
                onTap: () => context.push('/import', extra: (widget.file.path, widget.file.name)),
              ),
            YfCard.rows([
              for (final x in _marks.take(100))
                YfRow(
                  icon: Ph.mapPin,
                  title: x.name.isEmpty ? w('A place on the map') : x.name,
                  detail: x.text.isEmpty ? null : x.text,
                  onTap: () =>
                      Place.open(context, Spot(at: (x.lon, x.lat), name: x.name, note: x.text, source: 'file')),
                ),
            ]),
          ],
        ],
      ],
    );
  }
}

const followBy = Setting('file.by', 'walk');
