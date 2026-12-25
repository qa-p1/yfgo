import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/ui/turns.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../world/area_online.dart';
import '../world/film.dart';
import '../world/landmarks.dart';
import '../world/ways.dart';

/// For each turn of a way what stands there, by the number of the step.
final landmarksProvider = FutureProvider.autoDispose.family<Map<int, String>, Way>((ref, way) async {
  final online = ref.read(areaOnlineProvider);
  await online.best(way.line.first);
  final index = await online.best(way.line.last);
  if (index == null) return const {};
  final out = <int, String>{}, used = <String>{};
  for (final (i, s) in way.steps.indexed.take(60)) {
    if (s.act == YfAct.start || s.act == YfAct.arrive || s.act == YfAct.stop) continue;
    final at = way.line[s.at];
    final near = await index.near(
      lon: at.$1,
      lat: at.$2,
      only: const YfFilter(flags: [], open: false, kinds: seenAtCorners),
      within: 45,
      most: 6,
      when: Clock.unix,
    );
    final good = near.where((n) => n.place.name.isNotEmpty && n.place.name.split(' ').length <= 3).toList()
      ..sort((a, b) => (b.place.known - b.metres / 200).compareTo(a.place.known - a.metres / 200));
    final name = good.where((n) => !used.contains(n.place.name)).firstOrNull?.place.name;
    if (name != null) {
      used.add(name);
      out[i] = name;
    }
  }
  return out;
});

/// Every turn of the way. A tap shows the corner on the map.
class StepsCard extends ConsumerStatefulWidget {
  const StepsCard({super.key, required this.way, this.shade = const []});
  final Way way;

  /// The shade of both sides, for a way in the shade.
  final List<YfShadySides> shade;
  @override
  ConsumerState<StepsCard> createState() => _StepsCardState();
}

class _StepsCardState extends ConsumerState<StepsCard> {
  bool _all = false;

  /// The way as a film that rests at each turn.
  Film _film() {
    final way = widget.way, end = way.line.length - 1;
    return Film(w('The way'), [
      Chapter(ref.read(amountsProvider).way(way.metres), way.line, [
        for (final s in way.steps)
          if (s.act != YfAct.start)
            FilmStop(
              Spot(at: way.line[s.at.clamp(0, end)], name: stepWords(s)),
              at: s.at.clamp(0, end),
            ),
      ], quick: true),
    ]);
  }

  String? _side(YfStep s, YfStep? next) {
    for (final x in widget.shade) {
      if (x.from == s.at && next != null) {
        if ((x.left - x.right).abs() < 0.12) return null;
        return x.left > x.right
            ? w('the left side has {n}% shade', {'n': (x.left * 100).round()})
            : w('the right side has {n}% shade', {'n': (x.right * 100).round()});
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), steps = widget.way.steps;
    final marks = ref.watch(landmarksProvider(widget.way)).value ?? const {};
    const few = 8;
    final show = _all || steps.length <= few + 2 ? steps.length : few;
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasPage(ref, '/film') && widget.way.line.length > 1)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: MapChip(
                  icon: Ph.play,
                  label: w('Fly along it'),
                  raised: true,
                  onTap: () => context.push('/film', extra: _film()),
                ),
              ),
            ),
          for (var i = 0; i < show; i++)
            () {
              final s = steps[i], next = i + 1 < steps.length ? steps[i + 1] : null;
              final at = marks[i], side = _side(s, next);
              final under = [
                if (at != null) w('at {place}', {'place': at}),
                ?side,
              ];
              return YfPress(
                radius: YfRadii.badge,
                onTap: () => ref.read(mapProvider).fly(widget.way.line[s.at], zoom: 17.5),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      spacing: 14,
                      children: [
                        Icon(turnIcon(s.act), size: 24, color: p.accentText),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(stepWords(s), style: YfType.strong.copyWith(color: p.ink)),
                              if (under.isNotEmpty)
                                Text(under.join(', '), style: YfType.caption.copyWith(color: p.inkSoft)),
                            ],
                          ),
                        ),
                        if (next != null)
                          Text(m.way(next.metres - s.metres), style: YfType.numberSmall.copyWith(color: p.inkSoft)),
                      ],
                    ),
                  ),
                ),
              );
            }(),
          if (show < steps.length)
            YfQuietButton(
              label: wn(steps.length - show, 'Show {n} more', 'Show {n} more'),
              onTap: () => setState(() => _all = true),
            ),
        ],
      ),
    );
  }
}
