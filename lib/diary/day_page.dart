import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/visits.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/looks/inks.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../place/place.dart';
import '../search/search.dart';
import 'diary.dart';

IconData iconOfMove(YfMovedBy by) => switch (by) {
  YfMovedBy.walk => Ph.personSimpleWalk,
  YfMovedBy.bike => Ph.bicycle,
  YfMovedBy.motorbike => Ph.motorcycle,
  YfMovedBy.car => Ph.car,
  YfMovedBy.transit => Ph.train,
};

String wordOfMove(YfMovedBy by) => switch (by) {
  YfMovedBy.walk => w('Walked'),
  YfMovedBy.bike => w('Cycled'),
  YfMovedBy.motorbike => w('Rode'),
  YfMovedBy.car => w('Drove'),
  YfMovedBy.transit => w('Went by train'),
};

String colourOfMove(YfMovedBy by) => switch (by) {
  YfMovedBy.walk => Inks.people[2],
  YfMovedBy.bike => Inks.cycle,
  YfMovedBy.motorbike => Inks.people[4],
  YfMovedBy.car => Inks.people[1],
  YfMovedBy.transit => Inks.people[5],
};

/// "Where I was": one day as a line on the map, with its places and times.
class DayPage extends ConsumerStatefulWidget {
  const DayPage({super.key, this.day});
  final String? day;
  @override
  ConsumerState<DayPage> createState() => _DayPageState();
}

class _DayPageState extends ConsumerState<DayPage> with OnMap {
  late String _day = widget.day ?? dayOf(Clock.unix);

  @override
  void initState() {
    super.initState();
    // What was seen in the last minutes is shown too.
    final d = ref.read(diaryProvider.notifier);
    Future.microtask(() => d.settle().then((_) => mounted ? d.changed() : null));
  }

  @override
  List<String> get overlays => const ['lines', 'pins'];

  @override
  void drawOnMap() {
    final d = ref.read(diaryDayProvider(_day)).value;
    if (d == null) return hands.wipe(overlays);
    hands
      ..put(
        'lines',
        collection([
          for (final p in d.parts)
            if (p.trip case final t? when t.line.length > 1) lineOf(t.line, {'c': colourOfMove(t.by), 'w': 5}),
        ]),
      )
      ..mark([for (final (i, v) in d.visits.indexed) Pin((v.lon, v.lat), icon: '${i + 1}', id: 'v$i', order: 90 - i)]);
    final all = [for (final s in d.seen) s.at];
    if (all.isNotEmpty) hands.fit(all, most: 16);
  }

  void _go(String day) {
    setState(() => _day = day);
    WidgetsBinding.instance.addPostFrameCallback((_) => redraw());
  }

  void _step(int days) {
    final d = dateOf(_day), to = DateTime(d.year, d.month, d.day + days);
    if (!to.isAfter(moment(Clock.unix)))
      _go('${to.year}-${'${to.month}'.padLeft(2, '0')}-${'${to.day}'.padLeft(2, '0')}');
  }

  Future<void> _pick() async {
    final now = moment(Clock.unix);
    final d = await showDatePicker(
      context: context,
      initialDate: dateOf(_day),
      firstDate: DateTime(2005),
      lastDate: now,
    );
    if (d != null && mounted) _go(dayOf(d.millisecondsSinceEpoch ~/ 1000 + 43200));
  }

  Future<void> _visit(YfVisit v) async {
    final diary = ref.read(diaryProvider.notifier), a = ref.read(amountsProvider);
    final spot = await ref.read(visitSpotProvider(v).future);
    if (!mounted) return;
    final what = await showYfSheet<String>(
      context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(titleOf(spot), style: YfType.heading.copyWith(color: context.yf.ink)),
          for (final (id, icon, word) in [
            ('open', Ph.mapPin, w('Open the place')),
            ('name', Ph.pencilSimple, w('It was another place')),
            ('hour', Ph.eraser, w('Forget {a} to {b}', {'a': a.hour(v.from), 'b': a.hour(v.to)})),
            ('place', Ph.trash, w('Forget this place on every day')),
          ])
            Builder(
              builder: (context) => YfRow(
                icon: icon,
                title: word,
                trailing: const SizedBox.shrink(),
                onTap: () => Navigator.of(context).pop(id),
              ),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (what) {
      case 'open':
        await Place.open(context, spot);
      case 'name':
        final s = await Search.pick(context, title: w('Where were you?'));
        if (s != null) await diary.name(v, s);
      case 'hour':
        await diary.forgetTime(_day, v.from, v.to);
      case 'place':
        await diary.forgetPlace((v.lon, v.lat));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(diaryDayProvider(_day), (_, _) => redraw());
    final p = context.yf, a = ref.watch(amountsProvider), on = ref.watch(setting(diaryOn));
    final day = ref.watch(diaryDayProvider(_day)), d = day.value, days = ref.watch(diaryDaysProvider).value ?? const [];
    final today = _day == dayOf(Clock.unix);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(
            w('Diary'),
            actions: [
              YfIconButton(icon: Ph.magnifyingGlass, label: w('Find a day'), onTap: () => context.push('/diary/find')),
              YfIconButton(
                icon: Ph.gearSix,
                label: w('Settings of the diary'),
                onTap: () => context.push('/diary/more'),
              ),
            ],
          ),
          if (on || days.isNotEmpty)
            Row(
              children: [
                YfIconButton(icon: Ph.caretLeft, label: w('The day before'), onTap: () => _step(-1)),
                Expanded(
                  child: YfPress(
                    onTap: _pick,
                    radius: 14,
                    label: a.day(dateOf(_day).millisecondsSinceEpoch ~/ 1000 + 43200),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        today ? w('Today') : a.day(dateOf(_day).millisecondsSinceEpoch ~/ 1000 + 43200),
                        textAlign: TextAlign.center,
                        style: YfType.heading.copyWith(color: p.ink),
                      ),
                    ),
                  ),
                ),
                YfIconButton(icon: Ph.caretRight, label: w('The day after'), onTap: today ? null : () => _step(1)),
              ],
            ),
          if (d != null && d.metres > 50)
            Text(
              [
                w('{way} on the way', {'way': a.way(d.metres)}),
                if (d.walked > 50) w('{way} on foot', {'way': a.way(d.walked)}),
                wn(d.visits.length, 'one place', '{n} places'),
              ].join(', '),
              textAlign: TextAlign.center,
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
        ],
      ),
      children: [
        if (!on) const _Start(),
        if (day.hasError)
          CalmCard(AppFailure.of(day.error!).say, icon: Ph.notebook)
        else if (d == null)
          const RowsComing(rows: 4)
        else if (d.parts.isEmpty && (on || days.isNotEmpty))
          CalmCard(
            w('Nothing was written down on this day.'),
            icon: Ph.notebook,
            action: days.isEmpty || days.first == _day ? null : w('The last day with something'),
            onAction: () => _go(days.firstWhere((x) => x.compareTo(_day) < 0, orElse: () => days.first)),
          )
        else if (d.parts.isNotEmpty)
          YfCard(
            child: Column(
              children: [
                for (final (i, x) in d.parts.indexed)
                  if (x.visit case final v?)
                    _VisitRow(
                      v,
                      number: d.parts.take(i + 1).where((q) => q.visit != null).length,
                      onTap: () => _visit(v),
                    )
                  else if (x.trip case final t?)
                    _MoveRow(t),
              ],
            ),
          ),
        YfCard.rows([
          YfRow(
            icon: Ph.cloudFog,
            title: w('Fog of the city'),
            detail: w('The streets that you know, and how many are left'),
            onTap: () => context.push('/diary/fog'),
          ),
          YfRow(
            icon: Ph.trophy,
            title: w('Your year'),
            detail: w('Kilometres, countries, the longest walk'),
            onTap: () => context.push('/diary/year'),
          ),
          YfRow(
            icon: Ph.image,
            title: w('Photos on the map'),
            detail: w('Where each one was taken'),
            onTap: () => context.push('/diary/photos'),
          ),
          YfRow(
            icon: Ph.downloadSimple,
            title: w('Bring your Google Timeline'),
            onTap: () => context.push('/diary/more'),
          ),
        ]),
      ],
    );
  }
}

/// One honest sentence, and the switch.
class _Start extends ConsumerWidget {
  const _Start();
  @override
  Widget build(BuildContext context, WidgetRef ref) => YfCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Icon(Ph.notebook, size: 34, color: context.yf.ink),
        Text(w('Remember where I was'), style: YfType.heading.copyWith(color: context.yf.ink)),
        Text(
          w(
            'yfgo writes down where this device is, also with the screen off, into a file on this device. Nobody else gets it. You can forget an hour, a place or everything at any time.',
          ),
          style: YfType.body.copyWith(color: context.yf.inkSoft),
        ),
        YfPrimaryButton(
          label: w('Switch the diary on'),
          onTap: () async {
            final s = ref.read(settingsProvider.notifier);
            final no = await ref.read(meProvider.notifier).ask();
            if (!context.mounted) return;
            if (no != NoHere.none) {
              return showYfToast(context, w('yfgo may not know where you are. Allow it in the settings.'));
            }
            s.put(diaryOn, true);
          },
        ),
      ],
    ),
  );
}

class _VisitRow extends ConsumerWidget {
  const _VisitRow(this.v, {required this.number, required this.onTap});
  final YfVisit v;
  final int number;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider), s = ref.watch(visitSpotProvider(v)).value;
    return PlainRow(
      lead: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
        child: Text('$number', style: YfType.strong.copyWith(color: p.ink)),
      ),
      title: PlainRow.titleText(context, s == null ? '…' : titleOf(s)),
      under: Text(
        '${a.hour(v.from)} ${w('to')} ${a.hour(v.to)}, ${a.time((v.to - v.from).toDouble())}',
        style: YfType.caption.copyWith(color: p.inkSoft),
      ),
      onTap: () {
        ref.read(mapProvider).fly((v.lon, v.lat), zoom: 16.5);
        onTap();
      },
    );
  }
}

class _MoveRow extends ConsumerWidget {
  const _MoveRow(this.t);
  final YfMove t;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 9, top: 6, bottom: 6),
      child: Row(
        spacing: 18,
        children: [
          Icon(iconOfMove(t.by), size: 20, color: p.inkSoft),
          Expanded(
            child: Text(
              '${t.sure < 0.6 ? w('Went') : wordOfMove(t.by)} ${a.way(t.metres)}, ${a.time((t.to - t.from).toDouble())}',
              style: YfType.body.copyWith(color: p.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}
