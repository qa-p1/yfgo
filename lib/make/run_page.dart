import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';
import '../world/ways.dart';
import 'parts.dart';

/// A heart, a star, a word or a line of your own, laid on real streets to run or ride.
class RunPage extends ConsumerStatefulWidget {
  const RunPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<RunPage> createState() => _RunPageState();
}

class _RunPageState extends ConsumerState<RunPage> with OnMap {
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  final _run = Latest(), _words = TextEditingController();
  Timer? _wait;
  YfDrawForm _form = YfDrawForm.heart;
  YfBy _by = YfBy.walk;
  double _metres = 5000;
  List<Point> _own = const [], _wanted = const [];
  Way? _way;
  double _off = 0;
  bool _busy = false, _drawing = false;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _find() : null);
  }

  @override
  void dispose() {
    _wait?.cancel();
    _run.stop();
    _words.dispose();
    super.dispose();
  }

  bool get _ready => switch (_form) {
    YfDrawForm.words => _words.text.trim().isNotEmpty,
    YfDrawForm.own => _own.length > 2,
    _ => true,
  };

  Future<void> _find() async {
    if (!_ready) {
      setState(() => _way = null);
      return redraw();
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final roads = await streetsAt(ref, _at);
      final d = await _run(
        (stop) => roads.draw(
          middle: _at,
          form: _form,
          words: _words.text.trim(),
          own: [
            for (final p in _own) ...[p.$1, p.$2],
          ],
          metres: _metres,
          by: _by,
          stop: stop,
        ),
      );
      if (!mounted) return;
      setState(() {
        _way = Way(d.way);
        _wanted = pointsOf(d.wanted);
        _off = d.off;
        _busy = false;
      });
      redraw();
      unawaited(hands.fit([..._way!.line, ..._wanted]));
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!mounted || e.stopped) return;
      setState(() {
        _failure = e;
        _way = null;
        _busy = false;
      });
      redraw();
    }
  }

  void _soon() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 400), _find);
  }

  @override
  List<String> get overlays => const ['route', 'lines'];

  @override
  void drawOnMap() {
    final way = _way;
    hands
      ..put('route', collection([if (way != null) lineOf(way.line)]))
      ..put(
        'lines',
        collection([
          if (_wanted.length > 1 && way != null) lineOf(_wanted, const {'w': 2, 'o': 0.35}),
        ]),
      );
  }

  @override
  bool onMapTap(MapTap tap) {
    if (_drawing) return true;
    _at = tap.at;
    _find();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), way = _way;
    return MapPage(
      onMap: _drawing
          ? FingerLine(
              map: hands,
              onMove: (l) => hands.put(
                'lines',
                collection([
                  lineOf(l, const {'w': 5}),
                ]),
              ),
              onLine: (l) {
                var long = 0.0;
                for (var i = 1; i < l.length; i++) {
                  long += metresBetween(l[i - 1], l[i]);
                }
                setState(() {
                  _own = l;
                  _drawing = false;
                  _metres = long.clamp(800, 40000).toDouble();
                  _at = (
                    (l.map((x) => x.$1).reduce(math.min) + l.map((x) => x.$1).reduce(math.max)) / 2,
                    (l.map((x) => x.$2).reduce(math.min) + l.map((x) => x.$2).reduce(math.max)) / 2,
                  );
                });
                _find();
              },
            )
          : null,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Draw with your run')),
          Text(
            _drawing
                ? w('Draw your line on the map now.')
                : _busy
                ? w('Laying it on the streets …')
                : _failure != null
                ? _failure!.say
                : way == null
                ? w('Choose what to draw.')
                : '${a.way(way.metres)}, ${_off < 0.015
                      ? w('it fits very well')
                      : _off < 0.035
                      ? w('it fits well')
                      : w('it is hard to see here, try another middle')}',
            style: YfType.strong.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Start'),
        icon: PhFill.navigationArrow,
        busy: _busy,
        onTap: way == null || _busy
            ? null
            : () => context.push(
                '/guide',
                extra: Going(
                  way: way,
                  to: Spot(at: way.line.last, name: w('Back where you started'), source: 'you'),
                  home: true,
                ),
              ),
      ),
      children: [
        YfChips<YfDrawForm>(
          value: _form,
          choices: [
            YfChoice(YfDrawForm.heart, w('Heart'), icon: Ph.heart),
            YfChoice(YfDrawForm.star, w('Star'), icon: Ph.star),
            YfChoice(YfDrawForm.words, w('Letters'), icon: Ph.textAa),
            YfChoice(YfDrawForm.own, w('Your line'), icon: Ph.pencilSimple),
          ],
          onChanged: (x) {
            setState(() {
              _form = x;
              _drawing = x == YfDrawForm.own;
              _way = null;
              _wanted = const [];
            });
            redraw();
            if (!_drawing) _find();
          },
        ),
        if (_form == YfDrawForm.words)
          YfField(
            controller: _words,
            hint: w('Up to 12 letters or digits'),
            icon: Ph.textAa,
            onChanged: (_) => _soon(),
            onSubmitted: (_) => _find(),
          ),
        if (_form == YfDrawForm.own && !_drawing)
          YfQuietButton(
            label: w('Draw it again'),
            icon: Ph.pencilSimple,
            onPage: true,
            onTap: () => setState(() => _drawing = true),
          ),
        Slide(
          label: w('How far'),
          value: _metres / 1000,
          min: 1,
          max: _by == YfBy.walk ? 25 : 60,
          say: (v) => a.way(v * 1000),
          onChanged: (v) {
            setState(() => _metres = v * 1000);
            _soon();
          },
        ),
        YfChips<YfBy>(
          value: _by,
          choices: [
            YfChoice(YfBy.walk, w('On foot'), icon: Ph.personSimpleWalk),
            YfChoice(YfBy.bike, w('By bike'), icon: Ph.bicycle),
          ],
          onChanged: (x) {
            setState(() => _by = x);
            _find();
          },
        ),
        if (way != null)
          RowsCard([
            PlainRow(
              lead: const YfBadge(Ph.export),
              title: PlainRow.titleText(context, w('Heights, steps, save or send')),
              onTap: () => Directions.show(context, way.core, title: w('Draw with your run')),
            ),
          ]),
        Text(
          w('Tap the map to put it somewhere else. Streets in a grid draw best.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
