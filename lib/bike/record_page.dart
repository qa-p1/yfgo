import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/db/db.dart' hide Row;
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/climb_painter.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'record.dart';
import 'sensors.dart';

/// Minutes and seconds: 4:05, 1:02:09.
String clockOf(int seconds) {
  String two(int n) => '$n'.padLeft(2, '0');
  final h = seconds ~/ 3600, m = seconds ~/ 60 % 60, s = two(seconds % 60);
  return h > 0 ? '$h:${two(m)}:$s' : '$m:$s';
}

/// A number with a word under it.
class Fact extends StatelessWidget {
  const Fact(this.number, this.word, {super.key, this.large = false});
  final String number, word;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(number, style: (large ? YfType.headline : YfType.heading).copyWith(color: p.ink)),
          Text(word, style: YfType.caption.copyWith(color: p.inkSoft)),
        ],
      ),
    );
  }
}

/// Times for each kilometre, the quickest marked.
class Splits extends StatelessWidget {
  const Splits(this.splits, {super.key, required this.amounts});
  final List<int> splits;
  final Amounts amounts;
  @override
  Widget build(BuildContext context) {
    final p = context.yf, best = splits.reduce(math.min), worst = splits.reduce(math.max);
    final each = amounts.miles ? 1609.344 : 1000;
    return YfCard(
      child: Column(
        spacing: 8,
        children: [
          for (final (i, s) in splits.indexed)
            Semantics(
              label: '${i + 1}, ${clockOf(s)}, ${amounts.speed(each / s)} ${amounts.speedWord}',
              excludeSemantics: true,
              child: Row(
                spacing: 10,
                children: [
                  SizedBox(
                    width: 26 * MediaQuery.textScalerOf(context).scale(10) / 10,
                    child: Text('${i + 1}', style: YfType.number.copyWith(color: p.inkSoft)),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: (0.35 + 0.65 * best / s).clamp(0.2, 1),
                        child: Container(
                          height: 10,
                          decoration: BoxDecoration(
                            color: s == best && best != worst ? p.accent : p.raised,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(clockOf(s), style: YfType.number.copyWith(color: p.ink)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Records a ride: way, time, speed, climb, and what the sensors tell.
class RecordPage extends ConsumerStatefulWidget {
  const RecordPage({super.key});
  @override
  ConsumerState<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends ConsumerState<RecordPage> with OnMap {
  final _latest = Latest();
  bool _busy = false, _drop = false;

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['route'];

  @override
  void drawOnMap() {
    final v = ref.read(recordProvider);
    hands.put(
      'route',
      collection([
        for (final part in v.parts)
          if (part.length > 1) lineOf([for (final s in part) s.at]),
      ]),
    );
  }

  Future<void> _start() async {
    final me = ref.read(meProvider.notifier);
    if (ref.read(meProvider).no != NoHere.none && await me.ask() != NoHere.none) return;
    if (!mounted) return;
    await ref.read(recordProvider.notifier).start();
    if (!mounted) return;
    final at = ref.read(meProvider).at;
    if (at != null) {
      hands
        ..fly(at, zoom: 16)
        ..follow.value = Follow.centre;
    }
  }

  /// The same way back, with turns that are told.
  Future<void> _back() async {
    final n = ref.read(recordProvider.notifier), line = n.back, finder = ref.read(wayFinderProvider);
    if (line.length < 2) return;
    setState(() => _busy = true);
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      final to = Spot(at: line.last, name: w('Where you started'), source: 'you');
      final Way way;
      if (!mounted) return;
      if (roads != null && ref.read(regionsProvider).isNotEmpty) {
        way = await _latest(
          (stop) async => Way(
            await roads.shaped(
              line: [
                for (final p in line) ...[p.$1, p.$2],
              ],
              by: n.by,
              stop: stop,
            ),
          ),
        );
      } else {
        way = (await _latest((stop) => finder.find(WayAsk(stops: [line.first, line.last], by: n.by, most: 1), stop)))
            .first;
      }
      if (mounted)
        context.push(
          '/guide',
          extra: Going(way: way, to: to),
        );
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) showYfToast(context, e.say);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _finish() async {
    final v = ref.read(recordProvider),
        hour = Clock.now().hour,
        walk = ref.read(recordProvider.notifier).by.name == 'walk';
    final when = hour < 11 ? 0 : (hour < 17 ? 1 : 2);
    final name = walk
        ? [w('Morning walk'), w('Walk by day'), w('Evening walk')][when]
        : [w('Morning ride'), w('Ride by day'), w('Evening ride')][when];
    final id = await ref.read(recordProvider.notifier).finish(name);
    if (!mounted) return;
    if (id == null) {
      if (v.now != Recording.off) showYfToast(context, w('It was too short to keep.'));
      return;
    }
    context.push('/record/kept', extra: id);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(recordProvider, (_, _) => redraw());
    final v = ref.watch(recordProvider), n = ref.read(recordProvider.notifier), m = ref.watch(amountsProvider);
    final p = context.yf, s = n.sums, off = v.now == Recording.off;
    final heights = [
      for (final part in v.parts)
        for (final x in part) ?x.height,
    ];
    // At most 120 points of the climb.
    final step = math.max(1, heights.length ~/ 120);
    final t = ref.watch(sensorsProvider), by = ref.watch(setting(recordBy)), last = v.last;
    final (far, sec) = s.running;
    return MapPage(
      head: PageTop(
        w('Record'),
        actions: [
          if (!off)
            YfIconButton(icon: Ph.trash, label: w('Throw it away'), onTap: () => setState(() => _drop = !_drop)),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: switch (v.now) {
              Recording.off => YfPrimaryButton(label: w('Record'), icon: Ph.record, onTap: _start),
              Recording.held => YfPrimaryButton(label: w('Go on'), icon: PhFill.play, onTap: n.resume),
              _ => YfPrimaryButton(label: w('Hold'), icon: PhFill.pause, onTap: n.hold),
            },
          ),
          if (!off)
            Expanded(
              child: v.now == Recording.held
                  ? YfQuietButton(label: w('Finish'), icon: Ph.flagCheckered, onPage: true, onTap: _finish)
                  : YfQuietButton(
                      label: w('Way back'),
                      icon: Ph.arrowUUpLeft,
                      onPage: true,
                      onTap: _busy || v.empty ? null : _back,
                    ),
            ),
        ],
      ),
      children: [
        if (_drop && !off)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  w('Throw this recording away? It cannot be brought back.'),
                  style: YfType.strong.copyWith(color: p.ink),
                ),
                YfQuietButton(
                  label: w('Throw it away'),
                  icon: Ph.trash,
                  danger: true,
                  onTap: () {
                    setState(() => _drop = false);
                    n.drop();
                  },
                ),
                YfQuietButton(label: w('Keep it'), onTap: () => setState(() => _drop = false)),
              ],
            ),
          ),
        if (v.now == Recording.held)
          Text(w('On hold. Go on, or finish and keep it.'), style: YfType.body.copyWith(color: p.inkSoft))
        else if (v.now == Recording.still)
          Text(w('You stand. It goes on when you move.'), style: YfType.body.copyWith(color: p.inkSoft)),
        Wrap(
          spacing: 26,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Fact(m.way(s.metres), w('so far'), large: true),
            Fact(clockOf(s.moving), w('moving'), large: true),
            if (!off) ...[
              Fact('${m.speed(math.max(0, last?.speed ?? 0))} ${m.speedWord}', w('now'), large: true),
              Fact('${m.speed(s.mean)} ${m.speedWord}', w('on average')),
              Fact(m.height(s.climb), w('up')),
              if (t.heart ?? s.heart case final h?)
                Fact('$h', t.heart == null ? w('beats, on average') : w('beats a minute')),
              if (t.power ?? s.power case final x?) Fact('$x W', t.power == null ? w('on average') : w('power')),
              if (t.cadence case final c?) Fact('$c', w('turns a minute')),
            ],
          ],
        ),
        if (heights.length > 3)
          SizedBox(
            height: 62,
            child: CustomPaint(
              painter: ClimbPainter(
                [for (var i = 0; i < heights.length; i += step) heights[i]],
                line: p.accent,
                dot: p.surface,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        if (s.splits.isNotEmpty) ...[
          YfSection(m.miles ? w('Each mile') : w('Each kilometre'), note: '${m.way(far)}, ${clockOf(sec)}'),
          Splits(s.splits, amounts: m),
        ],
        if (off)
          YfSegmented<String>(
            values: const ['bike', 'walk'],
            labels: [w('Ride'), w('Walk or run')],
            value: by,
            onChanged: (x) => ref.read(settingsProvider.notifier).put(recordBy, x),
          ),
        YfCard.rows([
          YfRow(
            icon: Ph.heartbeat,
            title: w('Heart rate and power'),
            detail: t.mine.isEmpty
                ? w('Joins your strap by Bluetooth')
                : t.mine.any((x) => x.joined)
                ? w('Joined: {name}', {'name': t.mine.where((x) => x.joined).map((x) => x.name).join(', ')})
                : w('Not near: {name}', {'name': t.mine.map((x) => x.name).join(', ')}),
            onTap: () => context.push('/sensors'),
          ),
          YfSwitchRow(
            icon: Ph.pause,
            title: w('Pauses by itself'),
            detail: w('When you stand still'),
            value: ref.watch(setting(autoPause)),
            onChanged: (x) => ref.read(settingsProvider.notifier).put(autoPause, x),
          ),
          if (off)
            YfSwitchRow(
              icon: Ph.batteryHigh,
              title: w('Battery for days'),
              detail: w('A place every 60 m instead of every second. Best with the screen off'),
              value: ref.watch(setting(longRecord)),
              onChanged: (x) => ref.read(settingsProvider.notifier).put(longRecord, x),
            ),
        ]),
        if (off) const _Kept(),
      ],
    );
  }
}

/// The rides that were kept, the newest first.
class _Kept extends ConsumerWidget {
  const _Kept();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(amountsProvider);
    final l = [...?ref.watch(rowsProvider(Table.tracks)).value]
      ..sort((a, b) => ((b['when'] as num?) ?? 0).compareTo((a['when'] as num?) ?? 0));
    if (l.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.blocks,
      children: [
        YfSection(w('Kept')),
        YfCard.rows([
          for (final r in l.take(30))
            YfRow(
              icon: switch (r['by']) {
                'walk' => Ph.personSimpleWalk,
                'bike' => Ph.bicycle,
                _ => Ph.path,
              },
              title: '${r['name']}',
              detail: [
                m.day((r['when'] as num?)?.toInt() ?? 0),
                m.way((r['metres'] as num?)?.toDouble() ?? 0),
                if ((r['seconds'] as num? ?? 0) > 0) m.time((r['seconds'] as num).toDouble()),
              ].join(', '),
              onTap: () => context.push('/record/kept', extra: r.id),
            ),
        ]),
      ],
    );
  }
}

/// On the start page while something is recorded, or was when the app went away.
class RecordRuns extends ConsumerWidget {
  const RecordRuns({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(recordProvider), m = ref.watch(amountsProvider), s = ref.read(recordProvider.notifier).sums;
    if (v.now == Recording.off) return const SizedBox.shrink();
    return YfCard(
      child: YfRow(
        icon: Ph.record,
        title: v.now == Recording.held ? w('Recording is on hold') : w('Recording'),
        detail: '${m.way(s.metres)}, ${clockOf(s.moving)}',
        onTap: () => context.push('/record'),
      ),
    );
  }
}
