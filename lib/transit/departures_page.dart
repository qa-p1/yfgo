import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/ride_view.dart';
import '../world/rides.dart';

/// All that leaves a station in one direction.
class Leaving {
  Leaving(this.first);
  final Departure first;
  final List<Departure> all = [];

  /// The first one that is still caught by somebody who needs so many seconds to the stop.
  Departure? caught(int now, double walk) => all.where((d) => !d.cancelled && d.when - now >= walk - 20).firstOrNull;
}

/// Groups the departures of a station by line and direction, those that one can catch first on top.
List<Leaving> byDirection(Board b, int now, double walk) {
  final out = <String, Leaving>{};
  for (final d in b.leaves) {
    if (d.when < now - 30) continue;
    (out['${d.vehicle.line}|${d.vehicle.long}|${d.sign}'] ??= Leaving(d)).all.add(d);
  }
  int key(Leaving l) => l.caught(now, walk)?.when ?? 1 << 40;
  return out.values.toList()..sort((a, b) => key(a).compareTo(key(b)));
}

/// Seconds on foot to a stop, by the straight line.
double walkTo(double metres) => metres * 1.3 / 1.33;

/// What leaves near you, and which of it you can still catch.
class DeparturesPage extends ConsumerStatefulWidget {
  const DeparturesPage({super.key, this.around});
  final Spot? around;
  @override
  ConsumerState<DeparturesPage> createState() => _DeparturesPageState();
}

class _DeparturesPageState extends ConsumerState<DeparturesPage> with OnMap {
  List<Board>? _all;
  AppFailure? _failure;
  Map<String, (int, int)> _day = const {};
  Timer? _clock;
  int _asked = 0;

  Point? get _at => widget.around?.at ?? ref.read(meProvider).at;

  @override
  void initState() {
    super.initState();
    _ask();
    _clock = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!onTop) return;
      Clock.unix - _asked >= 40 ? _ask() : setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _ask() async {
    final at = _at;
    if (at == null) return;
    _asked = Clock.unix;
    try {
      final l = await ref.read(rideFinderProvider).boards(at);
      if (!mounted) return;
      // The first and the last of the day, where the timetable is saved.
      final times = await ref.sure(timesProvider.future), day = <String, (int, int)>{};
      if (times != null) {
        for (final b in l) {
          // Live departures come from afar, and the saved timetable still knows the day of the same station.
          final own = b.from.isEmpty ? b.id : (await times.around(at: b.at, metres: 250)).firstOrNull?.id;
          if (own == null) continue;
          final r = await times.firstLast(stop: own, when: Clock.unix);
          if (r.isEmpty) continue;
          day[b.id] = (
            r.map((x) => x.first.toInt()).reduce((a, b) => a < b ? a : b),
            r.map((x) => x.last.toInt()).reduce((a, b) => a > b ? a : b),
          );
        }
      }
      if (!mounted) return;
      final first = _all == null;
      setState(() {
        _all = l;
        _day = day;
        _failure = null;
      });
      if (first) redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted) setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() {
    final l = _all ?? const <Board>[];
    hands.mark([
      if (widget.around case final a?) Pin(a.at, icon: 'flag', id: 'to', order: 99),
      for (final (i, b) in l.indexed)
        Pin(b.at, icon: 'metro', id: 'b$i', text: b.name, size: 0.8, order: 20 - i, spot: _spot(b)),
    ]);
    final at = _at;
    if (l.isNotEmpty) hands.fit([?at, for (final b in l) b.at], most: 16.5);
  }

  Spot _spot(Board b) => Spot(at: b.at, name: b.name, kind: 'metro', source: b.from.isEmpty ? 'gtfs' : 'transitous');

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.at != null), (_, here) => here && _all == null ? _ask() : null);
    final p = context.yf, l = _all, m = ref.watch(amountsProvider), f = _failure;
    final here = widget.around != null || ref.watch(meProvider.select((m) => m.at != null));
    return MapPage(
      head: PageTop(
        widget.around == null ? w('Leaves near you') : w('Leaves near {place}', {'place': widget.around!.title}),
        actions: [YfIconButton(icon: Ph.subway, label: w('Metro map'), onTap: () => context.push('/metro'))],
      ),
      children: [
        if (!here)
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where are you?'),
            detail: w('Then I show what leaves around you.'),
            action: YfPrimaryButton(
              label: w('Use my location'),
              icon: Ph.crosshair,
              onTap: () => ref.read(meProvider.notifier).ask(),
            ),
          )
        else if (l == null && f == null)
          const RowsComing(rows: 5)
        else if (l == null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(f!.say, style: YfType.strong.copyWith(color: p.ink)),
                YfQuietButton(label: w('Try again'), icon: Ph.arrowClockwise, onTap: _ask),
              ],
            ),
          )
        else if (l.isEmpty)
          YfEmpty(
            icon: Ph.clock,
            title: w('Nothing is known here'),
            detail: ref.watch(setting(onlyOffline))
                ? w('No timetable is saved for this place, and "Only offline" is on.')
                : w('Within 1.2 km there is no stop with a public timetable.'),
          )
        else ...[
          for (final b in l) _BoardCard(b, day: _day[b.id], onTap: () => Place.open(context, _spot(b))),
          Text(
            l.any((b) => b.leaves.any((d) => d.live))
                ? w('Coloured: the first one you still catch on foot. "Live" comes from the vehicle itself.')
                : w('Coloured: the first one you still catch on foot. These are times of the timetable, not live.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
          if (l.first.from.isNotEmpty)
            Text(w('Found by {name}', {'name': l.first.from}), style: YfType.caption.copyWith(color: p.inkSoft)),
          if (f != null) Text(f.say, style: YfType.caption.copyWith(color: p.warn)),
        ],
        YfCard(
          child: YfRow(icon: Ph.bell, title: w('Wake me before my stop'), onTap: () => context.push('/wake')),
        ),
        if (l != null && _day.isNotEmpty)
          Text(
            w('First and last are those of today, {day}.', {'day': m.day(Clock.unix)}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}

class _BoardCard extends ConsumerWidget {
  const _BoardCard(this.board, {required this.onTap, this.day});
  final Board board;
  final (int, int)? day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), now = Clock.unix, walk = walkTo(board.metres);
    final rows = byDirection(board, now, walk);
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          YfPress(
            onTap: onTap,
            radius: YfRadii.badge,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: Text(board.name, style: YfType.heading.copyWith(color: p.ink)),
                  ),
                  Text(w('{time} on foot', {'time': m.time(walk)}), style: YfType.caption.copyWith(color: p.inkSoft)),
                ],
              ),
            ),
          ),
          if (rows.isEmpty) Text(w('Nothing more leaves today.'), style: YfType.body.copyWith(color: p.inkSoft)),
          for (final r in rows.take(6)) _Row(r, now: now, walk: walk),
          if (day case final d?)
            Text(
              w('First {a}, last {b}', {'a': m.hour(d.$1), 'b': m.hour(d.$2)}),
              style: YfType.caption.copyWith(color: d.$2 - now < 3600 && d.$2 > now ? p.warn : p.inkSoft),
            ),
        ],
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row(this.leaving, {required this.now, required this.walk});
  final Leaving leaving;
  final int now;
  final double walk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, d = leaving.first, m = ref.watch(amountsProvider), c = lineColour(d.vehicle, p);
    final caught = leaving.caught(now, walk), next = leaving.all.take(3).toList();
    final rough = d.about > 0, last = leaving.all.length == 1 && d.last;
    String minutes(Departure x) => '${((x.when - now) / 60).floor().clamp(0, 9999)}';
    final far = next.isNotEmpty && next.first.when - now > 5400;
    final under = [
      if (d.platform.isNotEmpty) w('Platform {n}', {'n': d.platform}),
      if (caught != null && caught.live)
        caught.when - caught.plan >= 60 ? w('live, {n} min late', {'n': (caught.when - caught.plan) ~/ 60}) : w('live'),
      if (last) w('the last one today'),
      if (next.any((x) => x.cancelled)) w('one is cancelled'),
      if (caught == null && next.isNotEmpty && !rough) w('too late for these on foot'),
    ].join(', ');
    return Semantics(
      label: [
        lineName(d.vehicle),
        d.sign,
        if (rough)
          w('about every {n} min', {'n': d.about})
        else
          for (final x in next) w('in {n} min', {'n': minutes(x)}),
        under,
      ].join(', '),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          spacing: 10,
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 34),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(YfRadii.pill)),
              child: d.vehicle.line.isEmpty || d.vehicle.line.length > 5
                  ? Icon(classIcon(d.vehicle), size: 16, color: onLine(c, p))
                  : Text(
                      d.vehicle.line,
                      textAlign: TextAlign.center,
                      style: YfType.small.weight(680).copyWith(color: onLine(c, p)),
                    ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.sign.isEmpty ? lineName(d.vehicle) : d.sign,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YfType.strong.copyWith(color: p.ink),
                  ),
                  if (under.isNotEmpty) Text(under, style: YfType.caption.copyWith(color: last ? p.warn : p.inkSoft)),
                ],
              ),
            ),
            if (rough)
              Text(w('every {n} min', {'n': d.about}), style: YfType.number.copyWith(color: p.inkSoft))
            else
              Text.rich(
                TextSpan(
                  children: [
                    for (final (i, x) in next.indexed)
                      TextSpan(
                        text: '${i > 0 ? '   ' : ''}${far ? m.hour(x.when) : minutes(x)}',
                        style: TextStyle(
                          color: identical(x, caught) ? p.accentText : p.inkFaint,
                          decoration: x.cancelled ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    if (!far)
                      TextSpan(
                        text: ' ${w('min')}',
                        style: TextStyle(color: p.inkSoft),
                      ),
                  ],
                ),
                style: YfType.number,
              ),
          ],
        ),
      ),
    );
  }
}
