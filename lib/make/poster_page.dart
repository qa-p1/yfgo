import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/look.dart';
import '../map/on_map.dart';
import '../map/yf_map.dart' show ownLook;
import '../world/area_online.dart';
import '../world/files.dart';
import '../world/regions.dart';
import '../world/drawing.dart';
import 'parts.dart';

/// Paper sizes in millimetres, upright.
const papers = [
  ('A4', 210.0, 297.0),
  ('A3', 297.0, 420.0),
  ('A2', 420.0, 594.0),
  ('30 x 40 cm', 300.0, 400.0),
  ('50 x 70 cm', 500.0, 700.0),
];

/// A poster of any part of the map, or with [party] a small drawn map with places and words for guests.
class PosterPage extends ConsumerStatefulWidget {
  const PosterPage({super.key, this.spot, this.party = false});
  final Spot? spot;
  final bool party;
  @override
  ConsumerState<PosterPage> createState() => _PosterPageState();
}

class _PosterPageState extends ConsumerState<PosterPage> with OnMap {
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  late double _metres = widget.party ? 1600 : 5000;
  late String _look = widget.party ? 'Paper' : 'Ink';
  late final _title = TextEditingController(text: widget.spot?.title ?? '');
  final _under = TextEditingController(), _label = TextEditingController();
  final _marks = <Mark>[];
  bool _across = false, _busy = true, _houses = true, _streets = false;
  int _paper = 0;
  Drawing? _d;
  AppFailure? _failure;
  double? _part;
  Timer? _wait;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _names();
      _bring(fly: true);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _title.dispose();
    _under.dispose();
    _label.dispose();
    super.dispose();
  }

  Look get _colours {
    final own = ref.read(settingsProvider.notifier).get(ownLook);
    return _look == 'Own' && own.isNotEmpty ? Look.fromJson(own) : Look.of(_look);
  }

  Plan get _plan {
    final (_, w, h) = papers[_paper];
    return Plan(
      wide: _across ? h : w,
      high: _across ? w : h,
      look: _colours,
      title: _title.text.trim(),
      under: _under.text.trim(),
      marks: List.of(_marks),
      buildings: _houses,
      names: _streets,
    );
  }

  /// The town and its place on earth, until the person writes something else.
  Future<void> _names() async {
    final (lon, lat) = _at;
    _under.text =
        '${lat.abs().toStringAsFixed(4)}° ${lat < 0 ? 'S' : 'N'}, ${lon.abs().toStringAsFixed(4)}° ${lon < 0 ? 'W' : 'E'}';
    if (_title.text.isNotEmpty || widget.party) return;
    try {
      final index = await ref.read(areaOnlineProvider).best(_at);
      final a = await index?.at(lon: lon, lat: lat);
      if (mounted && a != null && _title.text.isEmpty)
        setState(() => _title.text = a.city.isNotEmpty ? a.city : a.area);
    } on Object {
      // Without a name the person writes one.
    }
  }

  Future<void> _bring({bool fly = false}) async {
    final run = ++_run;
    setState(() {
      _busy = true;
      _failure = null;
    });
    if (fly) unawaited(hands.fit(_frame, most: 17));
    redraw();
    try {
      final d = await Drawing.bring(_at, _metres, _plan.aspect);
      if (!mounted || run != _run) return;
      setState(() {
        _d = d;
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

  void _soon() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 350), () => _bring(fly: true));
  }

  List<Point> get _frame {
    final b = boxAround(_at, _metres, _plan.aspect);
    return [(b.west, b.south), (b.east, b.south), (b.east, b.north), (b.west, b.north)];
  }

  @override
  List<String> get overlays => const ['area', 'pins'];

  @override
  void drawOnMap() {
    hands
      ..put(
        'area',
        collection([
          shapeOf([_frame], const {'o': 0.08, 'edge': 2.5}),
        ]),
      )
      ..mark([for (final m in _marks) Pin(m.at, icon: 'here', text: m.text)]);
  }

  /// A tap puts the words that were written there, or moves the picture.
  @override
  bool onMapTap(MapTap tap) {
    final t = _label.text.trim();
    if (t.isNotEmpty) {
      setState(() => _marks.add(Mark(tap.at, t)));
      _label.clear();
      FocusScope.of(context).unfocus();
      redraw();
    } else {
      _at = tap.at;
      if (_marks.isEmpty) _names();
      _bring();
    }
    return true;
  }

  Future<void> _make(String form) async {
    final d = _d, p = _plan;
    if (d == null) return;
    setState(() => _part = 0);
    try {
      final name = '${p.title.isEmpty ? 'yfgo' : p.title.replaceAll(RegExp(r'[^\w\- ]', unicode: true), '')}.$form';
      final Uint8List bytes;
      if (form == 'png') {
        final f = await writePng(
          File('${Folder.folder('out').path}/poster.png'),
          p,
          d,
          onPart: (x) => mounted ? setState(() => _part = x) : null,
        );
        bytes = await f.readAsBytes();
      } else if (form == 'pdf') {
        bytes = await pdfOf(p, d);
      } else {
        bytes = utf8.encode(await svgOf(p, d));
      }
      await shareFile(name, bytes);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _part = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, plan = _plan, a = ref.watch(amountsProvider), own = ref.watch(setting(ownLook)).isNotEmpty;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(widget.party ? w('Map for a party') : w('Poster')),
          Text(
            _label.text.trim().isNotEmpty ? w('Now tap the map where it is.') : w('Tap the map to choose the middle.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          for (final (form, label) in const [('png', 'Picture'), ('pdf', 'PDF'), ('svg', 'SVG')])
            Expanded(
              child: form == 'png'
                  ? YfPrimaryButton(
                      label: _part == null ? w(label) : '${(_part! * 100).round()}%',
                      busy: _part != null,
                      onTap: _d == null || _busy || _part != null ? null : () => _make(form),
                    )
                  : YfQuietButton(
                      label: w(label),
                      onPage: true,
                      onTap: _d == null || _busy || _part != null ? null : () => _make(form),
                    ),
            ),
        ],
      ),
      children: [
        if (widget.party) ...[
          YfField(
            controller: _label,
            hint: w('Words for a place, such as Parking'),
            icon: Ph.mapPin,
            onChanged: (_) => setState(() {}),
          ),
          if (_marks.isNotEmpty)
            YfCard.rows([
              for (final m in _marks)
                YfRow(
                  icon: Ph.mapPin,
                  title: m.text,
                  trailing: YfIconButton(
                    icon: Ph.x,
                    label: w('Take it away'),
                    onTap: () {
                      setState(() => _marks.remove(m));
                      redraw();
                    },
                  ),
                ),
            ]),
        ],
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: AspectRatio(
              aspectRatio: plan.wide / plan.high,
              child: AnimatedOpacity(
                opacity: _busy ? 0.5 : 1,
                duration: const Duration(milliseconds: 160),
                child: _d == null
                    ? ColoredBox(
                        color: p.raised,
                        child: Center(
                          child: Text(
                            _failure?.say ?? w('Drawing the streets …'),
                            textAlign: TextAlign.center,
                            style: YfType.body.copyWith(color: p.inkSoft),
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
        if (_failure != null && _d == null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _bring),
        YfChips<String>(
          value: _look,
          choices: [
            if (own) YfChoice('Own', w('Your own')),
            for (final l in Look.all)
              if (!l.satellite) YfChoice(l.name, w(l.name)),
          ],
          onChanged: (x) => setState(() => _look = x),
        ),
        Slide(
          label: w('How much of it'),
          value: math.log(_metres),
          min: math.log(500),
          max: math.log(40000),
          say: (v) => a.way(math.exp(v)),
          onChanged: (v) {
            setState(() => _metres = math.exp(v));
            _soon();
          },
        ),
        YfField(controller: _title, hint: w('Title'), icon: Ph.textAa, onChanged: (_) => setState(() {})),
        YfField(controller: _under, hint: w('A line under it'), onChanged: (_) => setState(() {})),
        YfChips<int>(
          value: _paper,
          choices: [for (final (i, (name, _, _)) in papers.indexed) YfChoice(i, name)],
          onChanged: (i) {
            setState(() => _paper = i);
            _bring();
          },
        ),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.arrowsOutSimple,
            title: w('Across'),
            value: _across,
            onChanged: (x) {
              setState(() => _across = x);
              _bring(fly: true);
            },
          ),
          YfSwitchRow(
            icon: Ph.buildings,
            title: w('Buildings'),
            value: _houses,
            onChanged: (x) => setState(() => _houses = x),
          ),
          YfSwitchRow(
            icon: Ph.textAa,
            title: w('Names of streets'),
            value: _streets,
            onChanged: (x) => setState(() => _streets = x),
          ),
        ]),
        Text(
          w('The picture has 300 dots for an inch. PDF and SVG are lines, sharp at any size.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

class PlanPainter extends CustomPainter {
  const PlanPainter(this.plan, this.d);
  final Plan plan;
  final Drawing d;
  @override
  void paint(Canvas c, Size s) => paintPlan(c, plan, d, s.width / plan.wide);
  @override
  bool shouldRepaint(PlanPainter o) =>
      o.d != d ||
      o.plan.title != plan.title ||
      o.plan.under != plan.under ||
      o.plan.look != plan.look ||
      o.plan.marks.length != plan.marks.length ||
      o.plan.buildings != plan.buildings ||
      o.plan.names != plan.names ||
      o.plan.metres != plan.metres ||
      o.plan.wide != plan.wide ||
      o.plan.high != plan.high;
}
