import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/errors.dart';
import '../core/hours.dart';
import '../core/link/same.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/fact_pill.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/style.dart' show hex;
import '../map/ui/place_row.dart';
import '../search/search.dart';
import '../world/ways.dart';
import 'bookings.dart';
import 'legs.dart';
import 'money.dart';
import 'plan.dart';
import 'stop_page.dart';
import 'trip.dart';

/// Which trip the page shows, and which of its days. Empty: the next one, and today or its first day.
final shownTrip = NotifierProvider<ShownTrip, (String, int)>(ShownTrip.new);

class ShownTrip extends Notifier<(String, int)> {
  @override
  (String, int) build() => ('', -1);
  void now(String id, [int day = -1]) => state = (id, day);
}

IconData travelIcon(Travel t) => switch (t) {
  Travel.walk => Ph.personSimpleWalk,
  Travel.car => Ph.car,
  Travel.moto => Ph.motorcycle,
  Travel.metro => Ph.train,
  Travel.bike => Ph.bicycle,
};

/// "Trips": the plan of the next one by day, and everything that belongs to it.
class TripsPage extends ConsumerStatefulWidget {
  const TripsPage({super.key});
  @override
  ConsumerState<TripsPage> createState() => _TripsPageState();
}

class _TripsPageState extends ConsumerState<TripsPage> with OnMap {
  Trip? _trip;
  int _day = 0;
  DayView? _view;
  String _drawn = '';
  bool _busy = false;
  late final DayActions _actions;

  @override
  void initState() {
    super.initState();
    _actions = ref.read(dayActions);
  }

  @override
  void dispose() {
    _actions.stop();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['route', 'alts', 'dots', 'pins'];

  @override
  void drawOnMap() {
    final t = _trip, v = _view;
    if (t == null || v == null) return;
    if (v.stands.isEmpty) {
      hands
        ..wipe(const ['route', 'alts', 'dots'])
        ..mark([Pin(t.where.at, icon: t.where.kind, text: t.where.title, id: 'where', spot: t.where)])
        ..fly(t.where.at, zoom: 12);
      return;
    }
    hands
      ..put(
        'route',
        collection([
          for (final s in v.stands)
            if (s.leg case final l? when l.line.length > 1)
              lineOf(l.line, {
                if (l.by == Travel.walk || !l.sure) 'dash': 1,
                if (!l.sure) 'c': hex(context.yf.inkFaint),
              }),
        ]),
      )
      ..mark([
        for (final (i, s) in v.stands.indexed)
          Pin(s.stop.spot.at, icon: '${i + 1}', id: 'day $i', order: 50 - i, spot: s.stop.spot),
      ])
      ..fit([
        for (final s in v.stands) ...[s.stop.spot.at, ...?s.leg?.line],
      ], most: 15.5);
  }

  Future<void> _add(Trip t) async {
    final all = ref.read(trips), day = _day, s = await Search.pick(context, title: w('Which place?'));
    if (s != null) await all.add(t.id, day, s);
  }

  Future<void> _best(Trip t) async {
    setState(() => _busy = true);
    try {
      final saved = await _actions.best(t, _day);
      // Somebody who went on to another page does not need it there.
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      showYfToast(
        context,
        saved == null
            ? w('This is the best order already.')
            : saved > 60
            ? w('{time} less on the way.', {'time': ref.read(amountsProvider).time(saved)})
            : w('In the best order for the opening hours.'),
      );
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!e.stopped && mounted) showYfToast(context, e.say);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(tripsProvider), p = context.yf;
    final (id, day) = ref.watch(shownTrip);
    final t = _trip = all.where((x) => x.id == id).firstOrNull ?? all.firstOrNull;
    if (t == null) {
      return MapPage(
        head: Text(w('Trips'), style: YfType.display.copyWith(color: p.ink)),
        bottom: YfPrimaryButton(label: w('Plan a trip'), icon: Ph.plus, onTap: () => context.push('/trips/new')),
        children: [
          CalmCard(
            w('Where to next?'),
            icon: Ph.suitcaseRolling,
            detail: w('Say where and when. yfgo proposes days that are really possible, and keeps it all offline.'),
          ),
        ],
      );
    }
    _day = (day < 0 || day >= t.days ? t.today ?? 0 : day).clamp(0, t.days - 1);
    final v = _view = ref.watch(dayProvider((t.id, _day))), m = ref.watch(amountsProvider);
    final key = '${t.id} $_day ${v?.busy} ${v?.stands.map((s) => '${s.stop.id}${s.leg?.metres}').join()}';
    if (key != _drawn) {
      _drawn = key;
      WidgetsBinding.instance.addPostFrameCallback((_) => redraw());
    }
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.headline.copyWith(color: p.ink),
                ),
              ),
              YfIconButton(
                icon: Ph.pencilSimple,
                label: w('Change {name}', {'name': t.name}),
                onTap: () => context.push('/trips/new', extra: t.id),
              ),
              if (hasPage(ref, '/same'))
                YfIconButton(
                  icon: Ph.usersThree,
                  label: w('Travel together'),
                  onTap: () => context.push('/same', extra: (SameWhat.trip, t.id, t.name)),
                ),
              YfIconButton(icon: Ph.plus, label: w('Plan a trip'), onTap: () => context.push('/trips/new')),
            ],
          ),
          if (all.length > 1)
            YfChips<String>(
              scroll: true,
              choices: [for (final x in all) YfChoice(x.id, x.name)],
              value: t.id,
              onChanged: (x) => ref.read(shownTrip.notifier).now(x),
            ),
          if (t.days > 1)
            YfChips<int>(
              scroll: true,
              choices: [for (var d = 0; d < t.days; d++) YfChoice(d, dayName(t.first + d))],
              value: _day,
              onChanged: (d) => ref.read(shownTrip.notifier).now(t.id, d),
            ),
        ],
      ),
      children: [..._plan(t, v, m), ..._more(t)],
    );
  }

  List<Widget> _plan(Trip t, DayView? v, Amounts m) {
    final p = context.yf, stands = v?.stands ?? const <Stand>[];
    final zone = OpenHours.zone(t.where.at.$1, t.where.at.$2, t.midnight(_day) + 43200);
    final books = [
      for (final r in ref.watch(tripThings((t.id, 'book'))))
        if (Booking.of(r) case final b when b.day == t.first + _day) b,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final title = t.title(_day);
    return [
      Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPress(
              radius: YfRadii.badge,
              label: w('Name and start of this day'),
              onTap: () => showYfSheet<void>(
                context,
                builder: (context) => DaySheet(trip: t, day: _day),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: YfSize.minTap),
                child: Row(
                  spacing: 8,
                  children: [
                    Flexible(
                      child: Text(
                        title.isNotEmpty ? title : dayName(t.first + _day, long: true),
                        style: YfType.title.copyWith(color: p.ink),
                      ),
                    ),
                    Icon(Ph.pencilSimple, size: 16, color: p.inkFaint),
                  ],
                ),
              ),
            ),
          ),
          if (v != null && stands.length > 1)
            Flexible(
              child: FactPill(
                w('{way} on foot', {'way': m.way(v.walked)}),
                icon: v.busy ? Ph.circleDashed : Ph.personSimpleWalk,
                accent: true,
              ),
            ),
        ],
      ),
      if (books.isNotEmpty)
        RowsCard([
          for (final b in books)
            PlainRow(
              lead: YfBadge(b.icon),
              title: PlainRow.titleText(context, b.title),
              under: PlainRow.underText(context, b.line(m)),
              onTap: () => context.push('/trips/book', extra: (t.id, b.id)),
            ),
        ]),
      if (stands.isEmpty)
        CalmCard(
          w('Nothing planned for this day.'),
          icon: Ph.sunHorizon,
          detail: w('Add a place, or let yfgo propose a day from what is around {name}.', {'name': t.where.title}),
        )
      else
        YfCard(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: stands.length,
            onReorderItem: (a, b) {
              final l = [for (final s in stands) s.stop];
              final x = l.removeAt(a);
              l.insert(b, x);
              ref.read(trips).order(l).ignore();
            },
            itemBuilder: (context, i) => _Stop(
              key: ValueKey(stands[i].stop.id),
              stand: stands[i],
              index: i,
              zone: zone,
              onTap: () => context.push('/trips/stop', extra: stands[i].stop.id),
            ),
          ),
        ),
      Row(
        spacing: 8,
        children: [
          Expanded(
            flex: 3,
            child: YfPrimaryButton(
              label: stands.isEmpty ? w('Fill my day') : w('Fill the rest'),
              icon: Ph.sparkle,
              onTap: () => context.push('/trips/fill', extra: (t.id, _day)),
            ),
          ),
          Expanded(
            flex: 2,
            child: YfQuietButton(label: w('Add'), icon: Ph.plus, onPage: true, onTap: () => _add(t)),
          ),
        ],
      ),
      if (stands.length > 2)
        YfQuietButton(
          label: _busy ? w('Looking for the best order') : w('Best order'),
          icon: Ph.path,
          onPage: true,
          onTap: _busy ? null : () => _best(t),
        ),
    ];
  }

  List<Widget> _more(Trip t) {
    final files = ref.watch(tripThings((t.id, 'file'))).length + ref.watch(tripThings((t.id, 'book'))).length;
    final pays = ref.watch(tripPays(t.id));
    Widget row(String to, IconData icon, String title, String under, {Object? extra}) => PlainRow(
      lead: YfBadge(icon),
      title: PlainRow.titleText(context, title),
      under: under.isEmpty ? null : PlainRow.underText(context, under),
      onTap: () => context.push(to, extra: extra ?? t.id),
    );
    return [
      RowsCard([
        row(
          '/trips/bookings',
          Ph.ticket,
          w('Tickets and bookings'),
          files == 0 ? w('Drop a PDF, and its times are in the plan') : wn(files, '{n} thing', '{n} things'),
        ),
        row(
          '/trips/money',
          Ph.wallet,
          w('Money'),
          pays.isEmpty ? w('Who paid what, in any currency') : wn(pays.length, '{n} payment', '{n} payments'),
        ),
        row('/trips/pack', Ph.handbag, w('Packing list'), w('From the weather and your plans')),
        row('/trips/country', Ph.info, w('Good to know'), w('Emergency, plugs, water, tips'), extra: t.where),
        if (hasPage(ref, '/trips/film')) row('/trips/film', Ph.filmStrip, w('Watch it'), w('A short film of the trip')),
        if (hasPage(ref, '/trips/paper')) row('/trips/paper', Ph.bookOpen, w('Trip as a book'), w('A PDF to print')),
        row('/offline/before', Ph.downloadSimple, w('Save this trip for offline'), w('10 km around each stop')),
      ]),
    ];
  }
}

/// One place of the day, with the way to it above.
class _Stop extends ConsumerWidget {
  const _Stop({super.key, required this.stand, required this.index, required this.zone, required this.onTap});
  final Stand stand;
  final int index, zone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), s = stand, leg = s.leg;
    String hour(int t) => m.hour(t, zone: zone);
    final bad = s.open == false || s.late > 300;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (leg != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 47, top: 3, bottom: 3),
            child: Row(
              spacing: 18,
              children: [
                Icon(travelIcon(leg.by), size: 18, color: p.inkSoft),
                Expanded(
                  child: Text(
                    [
                      leg.sure ? m.time(leg.seconds) : w('about {t}', {'t': m.time(leg.seconds)}),
                      m.way(leg.metres),
                    ].join(', '),
                    style: YfType.caption.copyWith(color: p.inkSoft),
                  ),
                ),
              ],
            ),
          ),
        Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                label: w('Move {place}', {'place': s.stop.spot.title}),
                child: SizedBox(
                  width: 30,
                  height: YfSize.minTap,
                  child: Icon(Ph.dotsSixVertical, size: 20, color: p.inkFaint),
                ),
              ),
            ),
            Expanded(
              child: PlainRow(
                lead: Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(YfRadii.badge)),
                  child: Text('${index + 1}', style: YfType.number.copyWith(color: p.accentText)),
                ),
                title: PlainRow.titleText(context, s.stop.spot.title),
                under: Text.rich(
                  TextSpan(
                    text: w('{a} to {b}', {'a': hour(s.come), 'b': hour(s.go)}),
                    children: [
                      if (s.late > 300)
                        TextSpan(
                          text: ', ${w('{t} too late', {'t': m.time(s.late.toDouble())})}',
                          style: TextStyle(color: p.warn),
                        )
                      else if (s.open == false)
                        TextSpan(
                          text: ', ${w('closed then')}',
                          style: TextStyle(color: p.warn),
                        )
                      else if (s.waits > 1200)
                        TextSpan(text: ', ${w('{t} free before', {'t': m.time(s.waits.toDouble())})}'),
                      if (s.stop.note.isNotEmpty) TextSpan(text: '\n${s.stop.note}'),
                    ],
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
                trailing: bad ? Icon(PhFill.warningCircle, size: 20, color: p.warn) : null,
                onTap: onTap,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
