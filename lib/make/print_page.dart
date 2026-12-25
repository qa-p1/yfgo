import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/folder.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/look.dart';
import '../map/on_map.dart';
import '../world/area_online.dart';
import '../world/drawing.dart';
import '../world/files.dart';
import '../world/regions.dart';
import 'poster_page.dart' show PlanPainter;

const _sheets = [
  ('A4', 210.0, 297.0),
  ('A5', 148.0, 210.0),
  ('A3', 297.0, 420.0),
  ('Letter', 215.9, 279.4), //
];
const _scales = [2500, 5000, 10000, 15000, 25000, 50000, 100000];

/// The map on paper to find the way with: with names, a true scale and the north.
class PrintPage extends ConsumerStatefulWidget {
  const PrintPage({super.key, this.spots = const []});

  /// What is marked on it.
  final List<Spot> spots;
  @override
  ConsumerState<PrintPage> createState() => _PrintPageState();
}

class _PrintPageState extends ConsumerState<PrintPage> with OnMap {
  late Point _at = widget.spots.length == 1 ? widget.spots.first.at : hands.middle;
  int _scale = 10000, _sheet = 0;
  bool _across = false, _own = true, _busy = true, _saves = false;
  String _look = 'Paper';
  final _title = TextEditingController();
  String _under = '';
  Drawing? _d;
  AppFailure? _failure;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    // The scale that comes closest to what is seen now.
    final s = hands.seen, wide = metresBetween((s.$1, (s.$2 + s.$4) / 2), (s.$3, (s.$2 + s.$4) / 2));
    if (wide > 0) {
      final want = wide / 0.194;
      _scale = _scales.reduce((a, b) => math.log(a / want).abs() < math.log(b / want).abs() ? a : b);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _name();
      _bring();
    });
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Plan get _plan {
    final (_, a, b) = _sheets[_sheet];
    final wide = _across ? b : a, high = _across ? a : b;
    final yours = _own ? ref.read(yourPlacesProvider).map((y) => y.spot) : const <Spot>[];
    return Plan(
      wide: wide,
      high: high,
      look: Look.of(_look),
      title: _title.text.trim(),
      under: _under,
      names: true,
      metres: (wide - 16) / 1000 * _scale,
      marks: [for (final s in widget.spots.followedBy(yours).take(300)) Mark(s.at, s.title)],
    );
  }

  Future<void> _name() async {
    try {
      final a = await (await ref.read(areaOnlineProvider).best(_at))?.at(lon: _at.$1, lat: _at.$2);
      if (mounted && a != null && _title.text.isEmpty) {
        setState(() => _title.text = a.area.isNotEmpty ? a.area : a.city);
      }
    } on Object {
      // Without a name the person writes one.
    }
  }

  Future<void> _bring() async {
    final run = ++_run, plan = _plan;
    setState(() {
      _busy = true;
      _failure = null;
    });
    redraw();
    unawaited(hands.fit(_frame, most: 18));
    try {
      final d = await Drawing.bring(_at, plan.metres, plan.aspect);
      if (!mounted || run != _run) return;
      setState(() {
        _d = d;
        _under = ref.read(amountsProvider).day(DateTime.now().millisecondsSinceEpoch ~/ 1000);
        _busy = false;
      });
    } on Object catch (e) {
      if (mounted && run == _run) {
        setState(() {
          _failure = AppFailure.of(e);
          _busy = false;
        });
      }
    }
  }

  List<Point> get _frame {
    final p = _plan, b = boxAround(_at, p.metres, p.aspect);
    return [(b.west, b.south), (b.east, b.south), (b.east, b.north), (b.west, b.north)];
  }

  @override
  List<String> get overlays => const ['area', 'pins'];
  @override
  void drawOnMap() => hands
    ..put(
      'area',
      collection([
        shapeOf([_frame], const {'o': 0.08, 'edge': 2.5}),
      ]),
    )
    ..mark([for (final s in widget.spots) Pin(s.at, icon: s.kind, text: s.title)]);

  @override
  bool onMapTap(MapTap tap) {
    _at = tap.at;
    _bring();
    return true;
  }

  Future<void> _make({required bool open}) async {
    final d = _d, p = _plan;
    if (d == null) return;
    setState(() => _saves = true);
    try {
      final bytes = await pdfOf(p, d),
          name = '${p.title.isEmpty ? 'yfgo' : p.title.replaceAll(RegExp(r'[^\w\- ]', unicode: true), '')}.pdf';
      if (!open) {
        await shareFile(name, bytes);
      } else {
        // The program for PDF files has the window for printing.
        final f = File('${Folder.folder('out').path}/print.pdf');
        await Folder.write(f, bytes);
        if (mounted) await openOut(context, f.uri.toString());
      }
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _saves = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, plan = _plan, computer = Platform.isLinux || Platform.isMacOS || Platform.isWindows;
    final ready = _d != null && !_busy && !_saves;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Print the map')),
          Text(w('Tap the map to choose the middle.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPrimaryButton(
              label: computer ? w('Print') : w('Print or send'),
              icon: Ph.printer,
              busy: _saves,
              onTap: ready ? () => _make(open: computer) : null,
            ),
          ),
          if (computer)
            Expanded(
              child: YfQuietButton(
                label: w('Save as PDF'),
                onPage: true,
                onTap: ready ? () => _make(open: false) : null,
              ),
            ),
        ],
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 330),
            child: AspectRatio(
              aspectRatio: plan.wide / plan.high,
              child: AnimatedOpacity(
                opacity: _busy ? 0.5 : 1,
                duration: const Duration(milliseconds: 160),
                child: _d == null
                    ? ColoredBox(
                        color: p.raised,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              _failure?.say ?? w('Drawing the streets …'),
                              textAlign: TextAlign.center,
                              style: YfType.body.copyWith(color: p.inkSoft),
                            ),
                          ),
                        ),
                      )
                    : RepaintBoundary(
                        child: CustomPaint(
                          painter: PlanPainter(plan, _d!),
                          child: Semantics(label: w('How it will look'), child: const SizedBox.expand()),
                        ),
                      ),
              ),
            ),
          ),
        ),
        if (_failure != null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _bring),
        YfSection(w('Scale')),
        YfChips<int>(
          value: _scale,
          choices: [for (final s in _scales) YfChoice(s, '1 : $s')],
          onChanged: (x) {
            _scale = x;
            _bring();
          },
        ),
        YfChips<int>(
          value: _sheet,
          choices: [for (final (i, (n, _, _)) in _sheets.indexed) YfChoice(i, n)],
          onChanged: (x) {
            _sheet = x;
            _bring();
          },
        ),
        YfChips<String>(
          value: _look,
          choices: [YfChoice('Paper', w('In colour')), YfChoice('Ink', w('Black on white'))],
          onChanged: (x) => setState(() => _look = x),
        ),
        YfField(controller: _title, hint: w('Title'), icon: Ph.textAa, onChanged: (_) => setState(() {})),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.arrowsOutSimple,
            title: w('Across'),
            value: _across,
            onChanged: (x) {
              _across = x;
              _bring();
            },
          ),
          YfSwitchRow(
            icon: Ph.bookmarkSimple,
            title: w('Your saved places'),
            value: _own,
            onChanged: (x) => setState(() => _own = x),
          ),
        ]),
        Text(
          w('One centimetre on the paper is {way}. Print it at 100 percent, not fitted to the page.', {
            'way': ref.watch(amountsProvider).way(_scale / 100),
          }),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
