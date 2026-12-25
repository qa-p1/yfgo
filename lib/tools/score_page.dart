import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/around.dart';
import 'from_here.dart';

/// What a day needs, with the kinds that count for it and how much it weighs.
const dayNeeds = [
  ('Food shop', Ph.basket, ['supermarket', 'convenience', 'greengrocer', 'market'], 3),
  ('Something to eat', Ph.forkKnife, ['restaurant', 'fast_food', 'cafe', 'bakery'], 2),
  ('Doctor or pharmacy', Ph.firstAid, ['pharmacy', 'doctor', 'clinic', 'hospital'], 2),
  ('School', Ph.graduationCap, ['school', 'kindergarten'], 2),
  ('Green', Ph.tree, ['park', 'garden', 'playground'], 2),
  ('Metro, train or bus', Ph.train, ['metro', 'train', 'bus_station', 'bus_stop', 'tram'], 3),
  ('Cash', Ph.money, ['atm', 'bank'], 1),
  ('Sport', Ph.barbell, ['gym', 'sports_centre', 'pitch', 'swimming_pool'], 1),
];

class Need {
  const Need(this.title, this.icon, this.weight, this.place, this.seconds, {this.more = 0});
  final String title;
  final IconData icon;
  final int weight;
  final YfPlace? place;
  final double seconds;

  /// So many others within the walk.
  final int more;

  /// All of its points up to ten minutes, none from 25 on.
  double get part => place == null ? 0 : (1 - (seconds / 60 - 10) / 15).clamp(0, 1);
}

/// Of a hundred.
int scoreOf(List<Need> l) {
  final all = l.fold(0, (a, n) => a + n.weight);
  return all == 0 ? 0 : (l.fold(0.0, (a, n) => a + n.weight * n.part) / all * 100).round();
}

/// What an address has within a walk of 15 minutes, with a score that explains itself.
class ScorePage extends ConsumerStatefulWidget {
  const ScorePage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends ConsumerState<ScorePage> with OnMap {
  late Spot _from = startOf(ref, widget.spot);
  final _run = Latest();
  List<Need>? _needs;
  AppFailure? _failure;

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

  Future<void> _ask() async {
    setState(() {
      _needs = null;
      _failure = null;
    });
    final at = _from.at;
    try {
      YfRoads? roads;
      try {
        roads = await streetsAt(ref, at);
      } on AppFailure catch (e) {
        Log.say('score', e.code); // then the distance is taken, a third longer
      }
      if (!mounted) return;
      final all = [for (final n in dayNeeds) await placesAt(ref, at, kinds: n.$3, within: 2200, most: 60)];
      if (!mounted) return;
      final out = await _run((stop) async {
        final reach = await roads?.reach(from: at, by: YfBy.walk, wish: YfWish.fast, seconds: 30 * 60, stop: stop);
        return [
          for (final (i, (title, icon, _, weight)) in dayNeeds.indexed)
            () {
              final l = all[i];
              if (l.isEmpty) return Need(title, icon, weight, null, 0);
              final t = reach?.at(
                places: [
                  for (final x in l) ...[x.place.lon, x.place.lat],
                ],
              );
              final s = [
                for (final (k, x) in l.indexed)
                  (x.place, t != null && t[k] >= 0 && t[k].isFinite ? t[k] : x.metres * 1.35 / 1.25),
              ]..sort((a, b) => a.$2.compareTo(b.$2));
              return Need(
                title,
                icon,
                weight,
                s.first.$1,
                s.first.$2,
                more: s.skip(1).where((x) => x.$2 <= 900).length,
              );
            }(),
        ];
      });
      if (!mounted) return;
      setState(() => _needs = out);
      redraw();
      hands.fit([
        at,
        for (final n in out)
          if (n.place case final x?) (x.lon, x.lat),
      ], most: 16);
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || !mounted) return;
      setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() => hands.mark([
    Pin(_from.at, icon: 'flag', order: 200),
    for (final (i, n) in (_needs ?? const <Need>[]).indexed)
      if (n.place case final x?) Pin((x.lon, x.lat), icon: x.kind, id: 's$i', size: 0.72, spot: Spot.of(x)),
  ]);

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), l = _needs;
    final score = l == null ? null : scoreOf(l);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(w('15 minute check')),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: 10,
            children: [
              Text(
                score == null ? '…' : '$score',
                style: YfType.headline.copyWith(color: p.ink, fontSize: 44, height: 1),
              ),
              Expanded(
                child: Text(switch (score) {
                  null => _failure?.say ?? w('Looking at what is around …'),
                  >= 85 => w('of 100. Everything a day needs is a walk away.'),
                  >= 60 => w('of 100. Most of a day works on foot.'),
                  >= 35 => w('of 100. Some of it is a walk away, the rest is not.'),
                  _ => w('of 100. For most things you need wheels here.'),
                }, style: YfType.body.copyWith(color: p.inkSoft)),
              ),
            ],
          ),
        ],
      ),
      children: [
        FromRow(
          spot: _from,
          title: w('This address. Tap to check another one.'),
          onChanged: (s) {
            _from = s;
            _ask();
          },
        ),
        if (l == null && _failure == null) const RowsComing(rows: 6),
        if (l != null)
          YfCard.rows([
            for (final n in l)
              YfRow(
                icon: n.icon,
                title: n.place == null
                    ? w(n.title)
                    : '${w(n.title)}: ${n.place!.name.isEmpty ? w('there is one') : n.place!.name}',
                detail: n.place == null
                    ? w('None within a walk')
                    : [
                        w('{t} on foot', {'t': a.time(n.seconds)}),
                        if (n.more > 0) wn(n.more, 'one more within 15 min', '{n} more within 15 min'),
                      ].join(', '),
                trailing: _Dots(n.part),
                onTap: n.place == null ? null : () => Place.open(context, Spot.of(n.place!)),
              ),
          ]),
        if (l != null)
          Text(
            w('Up to 10 minutes counts in full, from 25 minutes on nothing. Food and trains weigh most.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}

/// How well one need is met, in three dots.
class _Dots extends StatelessWidget {
  const _Dots(this.part);
  final double part;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      for (final x in const [0.05, 0.5, 0.9])
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: part >= x ? context.yf.accent : context.yf.line),
        ),
    ],
  );
}

/// The middle of a street.
Point middleOf(List<Point> l) => l[l.length ~/ 2];
