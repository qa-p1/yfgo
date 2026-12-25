import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/stop.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'save_page.dart';
import 'sizes.dart';
import 'ways.dart';

/// A way that somebody wants to have offline: from directions, or from a trip with its stays.
class TripAsk {
  const TripAsk({required this.line, this.stops = const [], this.name = ''});
  final List<Point> line;
  final List<Point> stops;
  final String name;
}

/// Saves a band along a way, wider at each stop.
class TripPage extends ConsumerStatefulWidget {
  const TripPage({super.key, this.ask});
  final TripAsk? ask;
  @override
  ConsumerState<TripPage> createState() => _TripPageState();
}

class _TripPageState extends ConsumerState<TripPage> with OnMap {
  Spot? _from, _to;
  late List<Point> _line = widget.ask?.line ?? const [];
  late List<Point> _stops = widget.ask?.stops ?? const [];
  double _wide = 3, _around = 10;
  int? _bytes;
  bool _busy = false;
  AppFailure? _failure;
  Timer? _soon;
  final _stop = YfStop();

  @override
  void initState() {
    super.initState();
    if (_line.isNotEmpty) _count();
  }

  @override
  void dispose() {
    _soon?.cancel();
    _stop.stop();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['area', 'route', 'pins'];

  /// Long ways: the band has less detail, and the stops have everything.
  YfShape get _shape {
    final stops = [for (final p in _stops) YfStopAt(lon: p.$1, lat: p.$2, metres: _around * 1000)];
    return _length > 150000
        ? YfShape.trip(line: _thin, metres: _wide * 1000, stops: stops)
        : YfShape.band(line: _thin, metres: _wide * 1000, stops: stops);
  }

  double get _length {
    var d = 0.0;
    for (var i = 1; i < _line.length; i++) {
      d += metresBetween(_line[i - 1], _line[i]);
    }
    return d;
  }

  /// A band of kilometres needs no corner every ten metres.
  List<Point> get _thin {
    final gap = _wide * 1000 / 8, out = <Point>[_line.first];
    for (final p in _line) {
      if (metresBetween(out.last, p) > gap) out.add(p);
    }
    if (out.last != _line.last) out.add(_line.last);
    return out;
  }

  @override
  void drawOnMap() {
    if (_line.length < 2) return;
    final rings = _shape.rings();
    hands
      ..shape('area', rings, filled: 0.12, edge: 2)
      ..line('route', _line)
      ..mark([
        for (final (i, s) in _stops.indexed) Pin(s, icon: i == _stops.length - 1 ? 'flag' : '${i + 1}', id: 't$i'),
      ])
      ..fit([for (final r in rings) ...r]);
  }

  Future<void> _pick(bool from) async {
    final s = await context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(from ? w('From') : w('To'))}');
    if (s == null || !mounted) return;
    setState(() => from ? _from = s : _to = s);
    await _find();
  }

  Future<void> _find() async {
    final to = _to, from = _from?.at ?? ref.read(meProvider).at;
    if (to == null || from == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final l = await ref.read(wayFinderProvider).find(WayAsk(stops: [from, to.at], by: YfBy.car, most: 1), _stop);
      if (!mounted) return;
      if (l.isEmpty) throw AppFailure('nothing', w('No way was found.'));
      setState(() {
        _line = l.first.line;
        _stops = [from, to.at];
        _busy = false;
      });
      redraw();
      _count();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) {
        setState(() {
          _busy = false;
          _failure = e;
        });
      }
    }
  }

  void _count() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 60), () async {
      if (_line.length < 2) return;
      try {
        final n = await ref.read(sizesProvider).map(_shape, 15);
        if (mounted) setState(() => _bytes = n);
      } on Object catch (e) {
        if (mounted) setState(() => _failure = AppFailure.of(e));
      }
    });
  }

  void _wider(void Function() f) {
    setState(f);
    redraw();
    _count();
  }

  String get _name => widget.ask?.name.isNotEmpty ?? false
      ? widget.ask!.name
      : _to == null
      ? w('My trip')
      : w('Way to {name}', {'name': titleOf(_to!)});

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), p = context.yf;
    final me = ref.watch(hereProvider), ready = _line.length > 1;
    String wide(double km) => a.way(km * 1000);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('Along a trip')),
          if (ready)
            Text(_bytes == null ? w('Counting') : a.bytes(_bytes!), style: YfType.display.copyWith(color: p.ink))
          else
            Text(
              w('A band along the way, with everything around the stops.'),
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
        ],
      ),
      bottom: ready
          ? YfPrimaryButton(
              icon: Ph.arrowRight,
              label: w('Choose what goes in'),
              onTap: () => context.push(
                '/offline/save',
                extra: SaveAsk(shape: _shape.toJson(), name: _name),
              ),
            )
          : null,
      children: [
        if (widget.ask == null)
          RowsCard([
            PlainRow(
              lead: Icon(Ph.circle, size: 20, color: p.inkSoft),
              title: PlainRow.titleText(
                context,
                _from != null
                    ? titleOf(_from!)
                    : me == null
                    ? w('Choose where it begins')
                    : w('From where you are'),
              ),
              onTap: () => _pick(true),
            ),
            PlainRow(
              lead: Icon(Ph.flag, size: 20, color: p.inkSoft),
              title: PlainRow.titleText(context, _to == null ? w('Choose where it ends') : titleOf(_to!)),
              onTap: () => _pick(false),
            ),
          ]),
        if (_busy) const RowsComing(rows: 1),
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info, action: w('Try again'), onAction: _find),
        if (ready)
          YfCard(
            child: Column(
              children: [
                YfSliderRow(
                  label: w('Beside the way'),
                  value: _wide,
                  min: 1,
                  max: 20,
                  unit: ' km',
                  onChanged: (v) => _wider(() => _wide = math.max(1, v.roundToDouble())),
                ),
                YfSliderRow(
                  label: w('Around stops'),
                  value: _around,
                  min: 2,
                  max: 40,
                  unit: ' km',
                  onChanged: (v) => _wider(() => _around = v.roundToDouble()),
                ),
                if (_length > 150000)
                  PlainRow.underText(
                    context,
                    w(
                      'The way is long, so houses and small streets are saved only around the stops. Beside it are {n}.',
                      {'n': wide(_wide)},
                    ),
                    lines: 4,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
