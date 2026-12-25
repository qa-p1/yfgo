import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/hours.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import 'legs.dart';
import 'trip.dart';

/// Asks for a time of the day, as minutes. Null when the person went back.
Future<int?> askTime(BuildContext context, int now) async {
  final t = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: now ~/ 60 % 24, minute: now % 60),
  );
  return t == null ? null : t.hour * 60 + t.minute;
}

/// The name of a day and when it begins.
class DaySheet extends ConsumerStatefulWidget {
  const DaySheet({super.key, required this.trip, required this.day});
  final Trip trip;
  final int day;
  @override
  ConsumerState<DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends ConsumerState<DaySheet> {
  late final _name = TextEditingController(text: widget.trip.title(widget.day));
  late int _begin = widget.trip.begins(widget.day);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _keep() {
    ref.read(trips).setDay(widget.trip, widget.day, title: _name.text.trim(), begin: _begin).ignore();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(amountsProvider), t = widget.trip;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(dayName(t.first + widget.day, long: true), style: YfType.heading.copyWith(color: context.yf.ink)),
        YfField(controller: _name, hint: w('Old city, beach, a day off'), onSubmitted: (_) => _keep()),
        YfQuietButton(
          label: w('Sets out at {t}', {'t': m.hour(_begin * 60, zone: 0)}),
          icon: Ph.clock,
          onTap: () async {
            final x = await askTime(context, _begin);
            if (x != null && mounted) setState(() => _begin = x);
          },
        ),
        YfPrimaryButton(label: w('Keep it'), onTap: _keep),
      ],
    );
  }
}

/// One place of a trip: when one comes, how long one stays, how one gets there, a note.
class StopPage extends ConsumerStatefulWidget {
  const StopPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<StopPage> createState() => _StopPageState();
}

class _StopPageState extends ConsumerState<StopPage> with OnMap {
  final _note = TextEditingController();
  bool _read = false;

  TripStop? _find() => ref.watch(stopProvider(widget.id));

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  void drawOnMap() {
    final s = ref.read(stopProvider(widget.id));
    if (s == null) return;
    showSpots(hands, [s.spot]);
    hands.fly(s.spot.at, zoom: 15);
  }

  @override
  Widget build(BuildContext context) {
    final s = _find(), t = s == null ? null : ref.watch(tripProvider('${s.row['trip']}'));
    if (s == null || t == null) return MapPage(head: PageTop(w('Trips')), children: const []);
    if (!_read) {
      _read = true;
      _note.text = s.note;
      WidgetsBinding.instance.addPostFrameCallback((_) => redraw());
    }
    final all = ref.read(trips), m = ref.watch(amountsProvider), p = context.yf;
    final stand = ref.watch(dayProvider((t.id, s.day)))?.stands.where((x) => x.stop.id == s.id).firstOrNull;
    final hours = stand == null || s.hours.isEmpty
        ? null
        : OpenHours.say(s.hours, s.spot.at.$1, s.spot.at.$2, m, when: stand.come);
    String long(int minutes) => m.time(minutes * 60.0);
    return MapPage(
      head: PageTop(
        s.spot.title,
        actions: [
          YfIconButton(
            icon: Ph.trash,
            label: w('Take {place} out', {'place': s.spot.title}),
            onTap: () {
              all.removeStop(s).ignore();
              showYfToast(context, w('Taken out.'), action: w('Undo'), onAction: () => all.bring(s));
              context.pop();
            },
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Directions'),
        icon: PhFill.navigationArrow,
        onTap: () => Directions.open(context, s.spot),
      ),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                children: [
                  Expanded(child: PlainRow.titleText(context, w('Stay {t}', {'t': long(s.stay)}))),
                  YfIconButton(
                    icon: Ph.minus,
                    label: w('Shorter'),
                    filled: true,
                    onTap: s.stay <= 5
                        ? null
                        : () => all.setStop(s, {'stay': s.stay - (s.stay > 30 ? 15 : 5)}).ignore(),
                  ),
                  const SizedBox(width: 6),
                  YfIconButton(
                    icon: Ph.plus,
                    label: w('Longer'),
                    filled: true,
                    onTap: s.stay >= 720
                        ? null
                        : () => all.setStop(s, {'stay': s.stay + (s.stay >= 30 ? 15 : 5)}).ignore(),
                  ),
                ],
              ),
              if (hours != null)
                Text(
                  w('When you come: {open}', {'open': hours.all}),
                  style: YfType.caption.copyWith(color: stand?.open == false ? p.warn : p.inkSoft),
                )
              else
                Text(hoursUnknown, style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
        ),
        RowsCard([
          PlainRow(
            lead: const YfBadge(Ph.clock),
            title: PlainRow.titleText(
              context,
              s.time == null ? w('Be there at a time') : w('There at {t}', {'t': m.hour(s.time! * 60, zone: 0)}),
            ),
            under: PlainRow.underText(context, w('For a table, a tour or a train')),
            trailing: s.time == null
                ? null
                : YfIconButton(
                    icon: Ph.x,
                    label: w('No fixed time'),
                    onTap: () => all.setStop(s, {'time': null}).ignore(),
                  ),
            onTap: () async {
              final x = await askTime(context, s.time ?? 12 * 60);
              if (x != null) await all.setStop(s, {'time': x});
            },
          ),
          if (t.days > 1)
            PlainRow(
              lead: const YfBadge(Ph.calendarBlank),
              title: PlainRow.titleText(context, dayName(t.first + s.day)),
              under: PlainRow.underText(context, w('Move it to another day')),
              onTap: () => _move(t, s),
            ),
          PlainRow(
            lead: const YfBadge(Ph.info),
            title: PlainRow.titleText(context, w('About this place')),
            onTap: () => Place.open(context, s.spot),
          ),
        ]),
        YfSection(w('How you get there')),
        YfChips<String>(
          choices: [
            YfChoice('', w('Best')),
            YfChoice('walk', w('On foot'), icon: Ph.personSimpleWalk),
            YfChoice('metro', w('Metro and bus'), icon: Ph.train),
            YfChoice('car', w('Car'), icon: Ph.car),
            YfChoice('moto', w('Motorbike'), icon: Ph.motorcycle),
            YfChoice('bike', w('Bicycle'), icon: Ph.bicycle),
          ],
          value: s.by,
          onChanged: (x) => all.setStop(s, {'by': x}).ignore(),
        ),
        YfField(
          controller: _note,
          hint: w('A note: what to see, who to ask for'),
          lines: 3,
          onPage: true,
          onChanged: (x) => all.setStop(s, {'note': x.trim()}).ignore(),
        ),
      ],
    );
  }

  Future<void> _move(Trip t, TripStop s) => showYfSheet<void>(
    context,
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Text(w('To which day?'), style: YfType.heading.copyWith(color: context.yf.ink)),
        for (var d = 0; d < t.days; d++)
          PlainRow(
            lead: YfBadge(d == s.day ? PhFill.calendarBlank : Ph.calendarBlank),
            title: PlainRow.titleText(context, dayName(t.first + d)),
            under: t.title(d).isEmpty ? null : PlainRow.underText(context, t.title(d)),
            onTap: () {
              ref.read(trips).setStop(s, {'day': d, 'at': 1e6}).ignore();
              Navigator.of(context).pop();
            },
          ),
      ],
    ),
  );
}
