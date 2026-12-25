import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/leave.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import 'legs.dart';
import 'plan.dart';
import 'stop_page.dart';
import 'trip.dart';

/// What the person said they like, kept for the next day.
const _liked = Setting<List<String>>('trips.likes', []);
const _back = Setting('trips.back', 21 * 60);

/// "Fill my day": a start, an end and what one likes, and yfgo proposes a day that is really possible.
class FillPage extends ConsumerStatefulWidget {
  const FillPage({super.key, required this.trip, required this.day});
  final String trip;
  final int day;
  @override
  ConsumerState<FillPage> createState() => _FillPageState();
}

class _FillPageState extends ConsumerState<FillPage> {
  Spot? _from;
  int? _begin;
  bool _busy = false;
  String? _nothing;

  static Map<String, (String, IconData)> get _names => {
    'sights': (w('Sights'), Ph.bank),
    'museums': (w('Museums'), Ph.palette),
    'nature': (w('Parks and nature'), Ph.tree),
    'views': (w('Views'), Ph.binoculars),
    'markets': (w('Markets'), Ph.shoppingBag),
    'faith': (w('Temples and churches'), Ph.handsPraying),
  };

  Future<void> _go(Trip t, List<Stand> now, Spot from, int begin) async {
    setState(() {
      _busy = true;
      _nothing = null;
    });
    final s = ref.read(settingsProvider.notifier), all = ref.read(trips), out = leaver(context);
    final midnight = t.midnight(widget.day), end = midnight + s.get(_back) * 60;
    try {
      final index = await ref.read(areaOnlineProvider).best(from.at);
      final kinds = kindsToFill(s.get(_liked).toSet());
      final near = <YfNear>[];
      // The known sights of a whole city, and food close to where one is.
      for (final (list, within, most) in [
        (
          [
            for (final k in kinds)
              if (stayOf(k) > 0 && !_eat.contains(k)) k,
          ],
          14000.0,
          900,
        ),
        (
          [
            for (final k in kinds)
              if (_eat.contains(k)) k,
          ],
          9000.0,
          900,
        ),
      ]) {
        near.addAll(
          await index?.near(
                lon: from.at.$1,
                lat: from.at.$2,
                only: YfFilter(flags: const [], open: false, kinds: list),
                within: within,
                most: most,
                when: begin,
              ) ??
              const [],
        );
      }
      if (!mounted) return;
      final maybe = [
        for (final n in near)
          if (worthGoing(n.place.name, n.place.kind, known: n.place.known, mapped: n.place.id >= 0))
            Maybe(Spot.of(n.place), known: n.place.known, hours: n.place.hours),
      ];
      final day = fillDay(
        maybe,
        from: from.at,
        back: t.where.at,
        begin: begin,
        end: end,
        midnight: midnight,
        taken: [for (final x in ref.read(tripStops(t.id))) x.spot],
        most: (9 - now.length).clamp(1, 9),
      );
      if (!mounted) return;
      if (day.isEmpty) {
        setState(() {
          _busy = false;
          _nothing = near.isEmpty
              ? w('No places are known here. Save the map of this area first, or go online.')
              : w('Nothing fits between these hours. Try a longer day, or like more things.');
        });
        return;
      }
      for (final f in day) {
        await all.add(t.id, widget.day, f.spot, stay: f.stay);
      }
      out();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _nothing = AppFailure.of(e).say;
        });
      }
    }
  }

  static const _eat = {'restaurant', 'fast_food', 'cafe', 'tea', 'ice_cream', 'sweets', 'bakery'};

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tripProvider(widget.trip)), m = ref.watch(amountsProvider), p = context.yf;
    if (t == null) return MapPage(head: PageTop(w('Fill my day')), children: const []);
    final s = ref.read(settingsProvider.notifier), liked = ref.watch(setting(_liked));
    final now = ref.watch(dayProvider((t.id, widget.day)))?.stands ?? const <Stand>[];
    final midnight = t.midnight(widget.day), last = now.lastOrNull;
    final from = _from ?? last?.stop.spot ?? t.where;
    final begin = _begin == null ? (last?.go ?? midnight + t.begins(widget.day) * 60) : midnight + _begin! * 60;
    final back = ref.watch(setting(_back));
    return MapPage(
      head: PageTop(now.isEmpty ? w('Fill my day') : w('Fill the rest')),
      bottom: YfPrimaryButton(
        label: _busy ? w('Putting a day together') : w('Propose it'),
        icon: Ph.sparkle,
        busy: _busy,
        onTap: _busy ? null : () => _go(t, now, from, begin),
      ),
      children: [
        RowsCard([
          PlainRow(
            lead: const YfBadge(Ph.mapPin),
            title: PlainRow.titleText(context, w('From {place}', {'place': from.title})),
            under: PlainRow.underText(context, w('Your hotel, or where the day begins')),
            onTap: () async {
              final x = await Search.pick(context, title: w('Where does the day begin?'));
              if (x != null && mounted) setState(() => _from = x);
            },
          ),
          PlainRow(
            lead: const YfBadge(Ph.sunHorizon),
            title: PlainRow.titleText(context, w('Begins at {t}', {'t': m.hour(begin - midnight, zone: 0)})),
            onTap: () async {
              final x = await askTime(context, (begin - midnight) ~/ 60);
              if (x != null && mounted) setState(() => _begin = x);
            },
          ),
          PlainRow(
            lead: const YfBadge(Ph.moon),
            title: PlainRow.titleText(context, w('Back at {t}', {'t': m.hour(back * 60, zone: 0)})),
            onTap: () async {
              final x = await askTime(context, back);
              if (x != null) s.put(_back, x);
            },
          ),
        ]),
        YfSection(w('What do you like?')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in _names.entries)
              _Like(
                label: e.value.$1,
                icon: e.value.$2,
                on: liked.contains(e.key),
                onTap: () => s.put(_liked, [
                  for (final x in liked)
                    if (x != e.key) x,
                  if (!liked.contains(e.key)) e.key,
                ]),
              ),
          ],
        ),
        Text(
          liked.isEmpty
              ? w('Nothing chosen: a bit of everything.')
              : w('Food at noon and in the evening, and a rest in the afternoon, are always in it.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        if (_nothing case final x?) CalmCard(x, icon: Ph.info),
      ],
    );
  }
}

class _Like extends StatelessWidget {
  const _Like({required this.label, required this.icon, required this.on, required this.onTap});
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.yf, ink = on ? p.onAccent : p.ink;
    return YfPress(
      onTap: onTap,
      selected: on,
      radius: YfRadii.chip,
      color: on ? p.accent : p.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(icon, size: 18, color: ink),
            Flexible(
              child: Text(label, style: YfType.strong.copyWith(color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}
