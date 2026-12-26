import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/hours.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/area_online.dart';
import '../world/regions.dart';

/// What somebody may need at once, always in the same order.
const helpKinds = [
  (['hospital'], 'Hospital'),
  (['police'], 'Police'),
  (['pharmacy'], 'Pharmacy'),
  (['toilets'], 'Toilet'),
  (['water'], 'Water'),
  (['atm', 'bank'], 'Cash'),
  (['fuel'], 'Fuel'),
  (['metro', 'train', 'bus_station'], 'Station'),
];

class NearestHelp {
  const NearestHelp(this.title, this.place, this.seconds, {this.guessed = false, this.metres = 0});
  final String title;
  final YfPlace? place;

  /// On foot over the streets.
  final double seconds;

  /// No street leads there in the time that was looked at: worked out from the distance.
  final bool guessed;
  final double metres;
}

/// The nearest one of each kind by real walking time. What is known to be closed now is left out.
Future<List<NearestHelp>> nearestHelp(Engine e, Point me, Latest run) => run((stop) async {
  YfReach? reach;
  try {
    reach = await e.roads?.reach(from: me, by: YfBy.walk, wish: YfWish.fast, seconds: 45 * 60, stop: stop);
  } on Object catch (e) {
    Log.warn('nearest', e); // without streets the distance is used
  }
  final out = <NearestHelp>[];
  for (final (kinds, title) in helpKinds) {
    final l =
        await e.index?.near(
          lon: me.$1,
          lat: me.$2,
          only: YfFilter(flags: const [], open: false, kinds: kinds),
          within: 40000,
          most: 14,
          when: Clock.unix,
        ) ??
        const <YfNear>[];
    final fine = [
      for (final n in l)
        if (!closedNow(n.place)) n,
    ];
    if (fine.isEmpty) {
      out.add(NearestHelp(title, null, 0));
      continue;
    }
    final t = reach?.at(
      places: [
        for (final n in fine) ...[n.place.lon, n.place.lat],
      ],
    );
    NearestHelp? best;
    for (final (i, n) in fine.indexed) {
      final s = t == null || i >= t.length ? -1.0 : t[i];
      final known = s >= 0 && s.isFinite;
      final h = NearestHelp(title, n.place, known ? s : n.metres * 1.35 / 1.25, guessed: !known, metres: n.metres);
      if (best == null || h.seconds < best.seconds) best = h;
    }
    out.add(best!);
  }
  return out;
});

/// The row of help: works with no internet, always in the same place.
class NearestPage extends ConsumerStatefulWidget {
  const NearestPage({super.key});
  @override
  ConsumerState<NearestPage> createState() => _NearestPageState();
}

class _NearestPageState extends ConsumerState<NearestPage> with OnMap {
  final _run = Latest();
  List<NearestHelp>? _all;
  AppFailure? _failure;
  Point? _for;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _run.stop();
    super.dispose();
  }

  Point? get _from => ref.read(meProvider).at;

  Future<void> _ask() async {
    final me = _from ?? hands.middle;
    _for = me;
    try {
      // What is on the device answers at once. Where nothing is saved, the places and streets around are loaded.
      final online = ref.read(areaOnlineProvider);
      if (_all == null) {
        final e = await ref.read(engineProvider.future);
        if (e.covers(me)) await _show(e, me);
      }
      // Nobody in need waits for all of it: what is known is shown at once, and again with each thing that comes.
      Future<void> show() async {
        if (!mounted) return;
        try {
          await _show(await ref.read(engineProvider.future), me);
        } on Object catch (x) {
          if (!AppFailure.of(x).stopped) rethrow;
        }
      }

      await Future.wait([
        () async {
          await for (final i in online.growing(me)) {
            if (i != null) await show();
          }
        }().catchError((Object e) => Log.warn('nearest', e)),
        online
            .roads([me])
            .timeout(const Duration(seconds: 15), onTimeout: () => false)
            .then((came) => came && _all != null ? show() : null),
      ]);
      await show();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  Future<void> _show(Engine e, Point me) async {
    final l = await nearestHelp(e, me, _run);
    if (!mounted) return;
    setState(() {
      _all = l;
      _failure = null;
    });
    redraw();
    final near = [
      me,
      for (final h in l)
        if (h.place != null && h.seconds < 1500) (h.place!.lon, h.place!.lat),
    ];
    aim(() => hands.fit(near, most: 16).ignore());
  }

  @override
  void drawOnMap() => showSpots(hands, [
    for (final h in _all ?? const <NearestHelp>[])
      if (h.place != null) Spot.of(h.place!),
  ]);

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), here = ref.watch(meProvider.select((m) => m.at)), l = _all;
    // A new place is asked for when the person walked on.
    ref.listen(meProvider, (_, n) {
      if (n.at != null && _for != null && metresBetween(n.at!, _for!) > 120) _ask();
    });
    return MapPage(
      head: PageTop(
        w('Nearest'),
        actions: [
          if (hasPage(ref, '/sos'))
            YfPress(
              onTap: () => context.push('/sos'),
              color: context.yf.warnSoft,
              radius: YfRadii.chip,
              child: SizedBox(
                height: YfSize.minTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Center(
                    widthFactor: 1,
                    child: Text(w('SOS'), style: YfType.strong.copyWith(color: context.yf.warn)),
                  ),
                ),
              ),
            ),
        ],
      ),
      children: [
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info, action: w('Try again'), onAction: _ask),
        if (here == null && l != null)
          CalmCard(
            w('This is around the middle of the map.'),
            icon: Ph.gpsFix,
            detail: w('yfgo does not know where you are.'),
            action: w('Find me'),
            onAction: () async {
              await ref.read(meProvider.notifier).ask();
              await _ask();
            },
          ),
        if (l == null && _failure == null) const RowsComing(rows: 8),
        if (l != null)
          RowsCard([
            for (final (i, h) in l.indexed)
              h.place == null
                  ? PlainRow(
                      lead: KindBadge(helpKinds[i].$1.first),
                      title: PlainRow.titleText(context, w(h.title)),
                      under: PlainRow.underText(context, w('None is known here')),
                    )
                  : PlainRow(
                      lead: KindBadge(helpKinds[i].$1.first),
                      title: PlainRow.titleText(context, w(h.title)),
                      under: PlainRow.underText(
                        context,
                        [
                          h.place!.name.isEmpty ? a.way(h.metres) : Spot.of(h.place!).title,
                          if (h.guessed) w('time is a guess'),
                        ].join(', '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Text(a.time(h.seconds), style: YfType.strong.copyWith(color: context.yf.ink)),
                          _Points(bearingTo(_for!, (h.place!.lon, h.place!.lat))),
                        ],
                      ),
                      onTap: () => Directions.open(context, Spot.of(h.place!), by: YfBy.walk),
                    ),
          ]),
        if (l != null)
          PlainRow.underText(
            context,
            w('Real walking time from where you are. What is closed now is left out. Works without internet.'),
            lines: 3,
          ),
      ],
    );
  }
}

/// An arrow that points there while the phone turns. Only it is drawn again when the compass moves.
class _Points extends ConsumerWidget {
  const _Points(this.bearing);
  final double bearing;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final north = ref.watch(meProvider.select((m) => m.compass >= 0 ? m.compass : 0.0));
    return Transform.rotate(
      angle: (bearing - north) * math.pi / 180,
      child: Icon(Ph.arrowUp, size: 18, color: context.yf.accentText),
    );
  }
}
