import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import 'trip.dart';
import 'trips_page.dart';

/// A new trip, or the name, the place and the days of one.
class NewTripPage extends ConsumerStatefulWidget {
  const NewTripPage({super.key, this.id});
  final String? id;
  @override
  ConsumerState<NewTripPage> createState() => _NewTripPageState();
}

class _NewTripPageState extends ConsumerState<NewTripPage> with Once {
  late final Trip? _old = widget.id == null ? null : ref.read(tripProvider(widget.id!));
  late final _name = TextEditingController(text: _old?.name ?? '');
  late Spot? _where = _old?.where;
  late int _first = _old?.first ?? Clock.now().toUtc().millisecondsSinceEpoch ~/ 86400000 + 1;
  late int _days = _old?.days ?? 2;

  @override
  void initState() {
    super.initState();
    // Made now and not when they are first drawn: a page that closes before could not make them any more.
    [_name];
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _date() async {
    DateTime of(int d) => DateTime.utc(1970).add(Duration(days: d));
    final now = of(_first),
        d = await showDatePicker(
          context: context,
          initialDate: DateTime(now.year, now.month, now.day),
          firstDate: DateTime(2000),
          lastDate: DateTime(Clock.now().year + 10),
        );
    if (d != null && mounted)
      setState(() => _first = DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000);
  }

  Future<void> _place() async {
    final s = await Search.pick(context, title: w('Where are you going?'));
    if (s != null && mounted) setState(() => _where = s);
  }

  Future<void> _keep() => once(() async {
    final all = ref.read(trips), at = _where!, out = leaver(context), shown = ref.read(shownTrip.notifier);
    if (_old case final t?) {
      await all.set(t.id, {
        'name': _name.text.trim().isEmpty ? at.title : _name.text.trim(),
        'where': at.toJson(),
        'first': _first,
        'days': _days,
      });
    } else {
      shown.now(await all.make(name: _name.text, where: at, first: _first, days: _days));
    }
    out();
  });

  Future<void> _remove(Trip t) => once(() async {
    final all = ref.read(trips);
    await all.remove(t.id);
    if (!mounted) return;
    showYfToast(context, w('Removed. It can be brought back for 30 days.'));
    leave(context);
  });

  @override
  Widget build(BuildContext context) {
    final p = context.yf, me = ref.watch(meProvider.select((m) => m.at)), at = _where;
    return MapPage(
      head: PageTop(
        _old == null ? w('Plan a trip') : w('Change this trip'),
        actions: [
          if (_old case final t?)
            YfIconButton(icon: Ph.trash, label: w('Remove {name}', {'name': t.name}), onTap: () => _remove(t)),
        ],
      ),
      bottom: YfPrimaryButton(
        label: _old == null ? w('Start planning') : w('Keep it'),
        icon: Ph.check,
        onTap: at == null ? null : _keep,
      ),
      children: [
        RowsCard([
          PlainRow(
            lead: at == null ? const YfBadge(Ph.mapPin) : KindBadge(at.kind),
            title: PlainRow.titleText(context, at?.title ?? w('Where are you going?')),
            under: PlainRow.underText(
              context,
              at == null
                  ? w('A city, a village, or your hotel')
                  : me != null && metresBetween(me, at.at) < 60000
                  ? w('Close to where you are')
                  : w('Tap to change it'),
            ),
            onTap: _place,
          ),
          PlainRow(
            lead: const YfBadge(Ph.calendarBlank),
            title: PlainRow.titleText(context, dayName(_first, long: true)),
            under: PlainRow.underText(context, w('The first day')),
            onTap: _date,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              spacing: YfSpace.m,
              children: [
                const YfBadge(Ph.sun),
                Expanded(child: PlainRow.titleText(context, wn(_days, '{n} day', '{n} days'))),
                YfIconButton(
                  icon: Ph.minus,
                  label: w('One day less'),
                  filled: true,
                  onTap: _days < 2 ? null : () => setState(() => _days--),
                ),
                YfIconButton(
                  icon: Ph.plus,
                  label: w('One day more'),
                  filled: true,
                  onTap: _days >= 60 ? null : () => setState(() => _days++),
                ),
              ],
            ),
          ),
        ]),
        YfField(controller: _name, icon: Ph.pencilSimple, hint: at?.title ?? w('A name for it'), onPage: true),
        Text(
          w('The plan stays on your devices. The map and the streets around it can be saved before you leave.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
