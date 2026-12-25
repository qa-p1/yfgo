import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/sheet/map_page.dart';
import '../core/speak.dart';
import '../core/spot.dart';
import '../core/steps.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/regions.dart';
import '../world/tales.dart';
import '../world/ways.dart';

/// "Phone in the pocket, stories in your ear": a walk past what has a story, told when one is there.
class WalkGuidePage extends ConsumerStatefulWidget {
  const WalkGuidePage({super.key, this.way});

  /// A way that is chosen already. Without one a round past the best known places is made.
  final Way? way;
  @override
  ConsumerState<WalkGuidePage> createState() => _WalkGuidePageState();
}

class _WalkGuidePageState extends ConsumerState<WalkGuidePage> with OnMap {
  final _latest = Latest();
  List<Tale>? _tales;
  Way? _way;
  AppFailure? _failure;
  bool _voice = true;

  @override
  void initState() {
    super.initState();
    Speak.can().then((x) => mounted ? setState(() => _voice = x) : null);
    _find();
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  Future<void> _find() async {
    final me = widget.way?.line.first ?? ref.read(meProvider).at;
    if (me == null) return;
    setState(() => _failure = null);
    try {
      final book = ref.read(taleBookProvider), chosen = widget.way;
      final near = chosen != null ? await _on(chosen) : await book.around(me, within: 1100, most: 24);
      // Four at a time, and only as many as a walk has room for.
      final l = <Tale>[], want = chosen == null ? 5 : 12;
      for (var i = 0; i < near.length && l.length < want; i += 4) {
        final some = await Future.wait([for (final p in near.skip(i).take(4)) book.of(p)]);
        l.addAll(some.whereType<Tale>());
        if (!mounted) return;
        if (l.isNotEmpty) setState(() => _tales = l.take(want).toList());
      }
      if (!mounted) return;
      final all = l.take(want).toList();
      if (chosen != null || all.isEmpty) {
        if (!mounted) return;
        setState(() {
          _tales = all;
          _way = chosen;
        });
        return redraw();
      }
      final finder = ref.read(wayFinderProvider), roads = ref.read(engineProvider.future).then((e) => e.roads);
      final (way, order) = await _latest((stop) async {
        final points = [me, for (final t in all) t.spot.at];
        final order = await _order(roads, points, stop);
        final way = (await finder.find(
          WayAsk(stops: [for (final i in order) points[i], me], by: YfBy.walk, wish: YfWish.quiet, most: 1),
          stop,
        )).first;
        return (way, order);
      });
      if (!mounted) return;
      setState(() {
        _way = way;
        _tales = [for (final i in order.skip(1)) all[i - 1]];
      });
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  /// What lies on a chosen way, in its order.
  Future<List<TalePlace>> _on(Way way) async {
    final book = ref.read(taleBookProvider), seen = <String, (double, TalePlace)>{};
    for (var m = 0.0; m < way.along.last; m += 400) {
      for (final t in await book.around(way.at(m).$1, within: 300)) {
        final (at, off) = way.nearest(t.spot.at);
        if (off <= 70) seen[t.key] = (at, t);
      }
    }
    return [for (final (_, t) in seen.values.toList()..sort((a, b) => a.$1.compareTo(b.$1))) t];
  }

  Future<List<int>> _order(Future<YfRoads?> engine, List<Point> l, YfStop stop) async {
    try {
      final roads = await engine;
      if (roads != null) {
        return await roads.order(
          stops: l,
          fixed: [for (var i = 0; i < l.length; i++) i == 0],
          by: YfBy.walk,
          back: true,
          stop: stop,
        );
      }
    } on YfError catch (e) {
      if (e.code == 'stopped') rethrow;
    }
    // Around the middle, like the hand of a clock.
    final m = (l.fold(0.0, (s, p) => s + p.$1) / l.length, l.fold(0.0, (s, p) => s + p.$2) / l.length);
    final from = bearingTo(m, l.first);
    double turn(int i) => (bearingTo(m, l[i]) - from + 360) % 360;
    return [
      0,
      ...[for (var i = 1; i < l.length; i++) i]..sort((a, b) => turn(a).compareTo(turn(b))),
    ];
  }

  @override
  List<String> get overlays => const ['route', 'pins'];

  @override
  void drawOnMap() {
    final way = _way, l = _tales ?? const <Tale>[];
    hands.put('route', collection([if (way != null) lineOf(way.line)]));
    hands.mark([
      for (final (i, t) in l.indexed)
        Pin(t.spot.at, icon: '${math.min(i + 1, 20)}', text: t.spot.title, id: 't$i', order: 50 - i, spot: t.spot),
    ]);
    final line = way?.line ?? [for (final t in l) t.spot.at];
    if (line.length > 1) hands.fit(line);
  }

  void _start() {
    final way = _way;
    ref.read(talesProvider.notifier).tell(true);
    if (way == null) return;
    final round = metresBetween(way.line.first, way.line.last) < 60;
    context.push(
      '/guide',
      extra: Going(
        way: way,
        to: Spot(at: way.line.last, name: round ? w('Back where you started') : w('The end of the way'), source: 'you'),
        home: round,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.at != null), (_, here) => here && _tales == null ? _find() : null);
    final p = context.yf, v = ref.watch(talesProvider), n = ref.read(talesProvider.notifier), l = _tales;
    final foot = ref.watch(onFootProvider), here = ref.watch(meProvider.select((m) => m.at != null)), way = _way;
    final heading = ref.watch(meProvider.select((m) => m.compass >= 0 || (m.here?.heading ?? -1) >= 0));
    return MapPage(
      head: PageTop(w('Walking guide')),
      bottom: way == null
          ? null
          : YfPrimaryButton(
              label: w('Start walking'),
              icon: PhFill.play,
              trailing: foot.long(way.metres, way.seconds),
              onTap: _start,
            ),
      children: [
        if (v.now case final t? when v.on || v.told.isEmpty)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(w('Telling you now'), style: YfType.caption.copyWith(color: p.inkSoft)),
                Text(t.spot.title, style: YfType.heading.copyWith(color: p.ink)),
                Text(t.text, style: YfType.body.copyWith(color: p.ink)),
                if (t.from.isNotEmpty)
                  Text(w('{name}, CC BY-SA 4.0', {'name': t.from}), style: YfType.caption.copyWith(color: p.inkSoft)),
              ],
            ),
          )
        else
          Text(w('Phone in the pocket, stories in your ear'), style: YfType.heading.copyWith(color: p.ink)),
        if (!_voice)
          Text(
            w('This computer has no program that speaks. The stories are shown here.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        if (!here && widget.way == null)
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where are you?'),
            detail: w('The stories are those around you.'),
            action: YfPrimaryButton(
              label: w('Use my location'),
              icon: Ph.crosshair,
              onTap: () => ref.read(meProvider.notifier).ask(),
            ),
          )
        else if (l == null && _failure == null)
          const RowsComing(rows: 4)
        else if (l != null && l.isEmpty)
          YfEmpty(
            icon: Ph.headphones,
            title: w('No stories are known here'),
            detail: w('Nothing around has an article or a date on the map. With the internet there may be more.'),
          )
        else if (l != null)
          YfCard.rows([
            for (final t in l)
              YfRow(
                icon: Ph.speakerHigh,
                title: t.spot.title,
                detail: t.text.length > 78 ? '${t.text.substring(0, 74).trimRight()}…' : t.text,
                onTap: () => n.hear(t),
              ),
          ]),
        if (_failure case final f?) Text(f.say, style: YfType.body.copyWith(color: p.warn)),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.headphones,
            title: w('Tell me what I pass'),
            detail: w('Without a way, wherever you walk. Each story once a month.'),
            value: v.on,
            onChanged: n.tell,
          ),
          // Without a compass nobody knows what is in front, but while one walks.
          if (Platform.isAndroid || Platform.isIOS || heading)
            YfSwitchRow(
              icon: Ph.ear,
              title: w('Name what is in front of me'),
              detail: w('Turn around and listen. A tick comes from its side.'),
              value: v.facing,
              onChanged: n.face,
            ),
        ]),
        if (v.told.isNotEmpty) ...[
          YfSection(w('Told on this walk')),
          YfCard.rows([
            for (final t in v.told.take(20)) YfRow(icon: Ph.speakerHigh, title: t.spot.title, onTap: () => n.hear(t)),
          ]),
        ],
      ],
    );
  }
}

/// On the start page while stories are told without guidance.
class TalesRun extends ConsumerWidget {
  const TalesRun({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(talesProvider), n = ref.read(talesProvider.notifier);
    if (!v.on && !v.facing) return const SizedBox.shrink();
    return YfCard(
      child: YfRow(
        icon: Ph.headphones,
        title: w('Walking guide'),
        detail: v.now?.spot.title ?? w('Stories of what you pass'),
        trailing: YfIconButton(
          icon: Ph.x,
          label: w('Stop'),
          onTap: () {
            n
              ..tell(false)
              ..face(false);
          },
        ),
        onTap: () => context.push('/walk/guide'),
      ),
    );
  }
}
