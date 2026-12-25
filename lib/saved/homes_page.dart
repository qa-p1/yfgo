import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/leave.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../directions/directions.dart';
import '../map/kinds.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';

/// Home, work, and any other place with a name and the time it is used: school, gym, mum. The hours of one are kept with it as
/// `from`, `to` (minutes of the day) and `days` (1 is Monday).
class HomesPage extends ConsumerWidget {
  const HomesPage({super.key});

  static String when(YourPlace y, WidgetRef ref) {
    final a = (y.row['from'] as num?)?.toInt(), b = (y.row['to'] as num?)?.toInt();
    final days = (y.row['days'] as List?)?.cast<num>().map((d) => d.toInt()).toList() ?? const <int>[];
    if (a == null || b == null) return '';
    final m = ref.read(amountsProvider);
    String t(int x) => m.hour(x * 60, zone: 0);
    final names = [w('Mon'), w('Tue'), w('Wed'), w('Thu'), w('Fri'), w('Sat'), w('Sun')];
    final d = days.isEmpty || days.length == 7
        ? w('every day')
        : (days.length == 5 && !days.contains(6) && !days.contains(7))
        ? w('on weekdays')
        : [for (final x in days) names[x - 1]].join(', ');
    return w('{a} to {b}, {days}', {'a': t(a), 'b': t(b), 'days': d});
  }

  Future<void> _set(BuildContext context, WidgetRef ref, String role) async {
    final yours = ref.read(yourPlaces);
    final s = await Search.pick(context, title: role == 'home' ? w('Where is home?') : w('Where do you work?'));
    if (s != null) await yours.role(s, role);
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final s = await Search.pick(context, title: w('Which place?'));
    if (s == null || !context.mounted) return;
    await showYfSheet<void>(context, builder: (context) => _NameAndTime(spot: s));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(yourPlacesProvider);
    final home = ref.watch(roleProvider('home')), work = ref.watch(roleProvider('work'));
    final others = [
      for (final y in all)
        if (y.own.isNotEmpty && y.role != 'home' && y.role != 'work') y,
    ];
    Widget row(YourPlace? y, String role, String title, IconData icon, String empty) => PlainRow(
      lead: YfBadge(icon),
      title: PlainRow.titleText(context, title),
      under: PlainRow.underText(
        context,
        y == null ? empty : [titleOf(y.spot), when(y, ref)].where((s) => s.isNotEmpty).join(', '),
      ),
      trailing: y == null
          ? null
          : YfIconButton(
              icon: Ph.pencilSimple,
              label: w('Change {name}', {'name': title}),
              onTap: () => showYfSheet<void>(
                context,
                builder: (context) => _NameAndTime(spot: y.spot, role: role),
              ),
            ),
      onTap: y == null ? () => _set(context, ref, role) : () => Directions.open(context, y.spot),
    );
    return MapPage(
      head: PageTop(w('Home, work and more')),
      bottom: YfPrimaryButton(label: w('Add a place'), icon: Ph.plus, onTap: () => _add(context, ref)),
      children: [
        RowsCard([
          row(home, 'home', w('Home'), Ph.house, w('Tap to say where it is')),
          row(work, 'work', w('Work'), Ph.briefcase, w('Tap to say where it is')),
          for (final y in others) row(y, '', y.own, Kinds.of(y.spot.kind).icon, ''),
        ]),
        Text(
          w(
            'With a time, yfgo offers the way there when you usually go. Say or type a name, and search finds it first.',
          ),
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
      ],
    );
  }
}

class _NameAndTime extends ConsumerStatefulWidget {
  const _NameAndTime({required this.spot, this.role = ''});
  final Spot spot;
  final String role;
  @override
  ConsumerState<_NameAndTime> createState() => _NameAndTimeState();
}

class _NameAndTimeState extends ConsumerState<_NameAndTime> {
  late final YourPlace? _old = ref.read(yourPlaceProvider(widget.spot));
  late final _name = TextEditingController(text: _old?.own ?? '');
  late int? _from = (_old?.row['from'] as num?)?.toInt(), _to = (_old?.row['to'] as num?)?.toInt();
  late final Set<int> _days = {...?(_old?.row['days'] as List?)?.cast<num>().map((d) => d.toInt())};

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

  Future<void> _time(bool first) async {
    final now = first ? _from ?? 9 * 60 : _to ?? 18 * 60;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60),
    );
    if (t == null || !mounted) return;
    setState(() {
      final v = t.hour * 60 + t.minute;
      if (first) {
        _from = v;
        _to ??= (v + 60) % 1440;
      } else {
        _to = v;
        _from ??= (v + 1380) % 1440;
      }
    });
  }

  void _keep() {
    ref.read(yourPlaces).set(widget.spot, {
      if (widget.role.isEmpty) 'own': _name.text.trim(),
      'from': _from,
      'to': _to,
      'days': _days.toList()..sort(),
    }).ignore();
    leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider);
    String t(int? x, String none) => x == null ? none : m.hour(x * 60, zone: 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(titleOf(widget.spot), style: YfType.heading.copyWith(color: p.ink)),
        if (widget.role.isEmpty) YfField(controller: _name, hint: w('Gym, school, mum'), autofocus: _old == null),
        Text(w('When are you there?'), style: YfType.strong.copyWith(color: p.ink)),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: YfQuietButton(label: t(_from, w('From')), icon: Ph.clock, onTap: () => _time(true)),
            ),
            Expanded(
              child: YfQuietButton(label: t(_to, w('To')), icon: Ph.clock, onTap: () => _time(false)),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (i, d) in [w('Mon'), w('Tue'), w('Wed'), w('Thu'), w('Fri'), w('Sat'), w('Sun')].indexed)
              YfPress(
                onTap: () => setState(() => _days.contains(i + 1) ? _days.remove(i + 1) : _days.add(i + 1)),
                selected: _days.contains(i + 1),
                radius: YfRadii.chip,
                color: _days.contains(i + 1) ? p.accent : p.raised,
                child: SizedBox(
                  width: YfSize.minTap,
                  height: YfSize.minTap,
                  child: Center(
                    child: Text(
                      d,
                      style: YfType.caption.weight(640).copyWith(color: _days.contains(i + 1) ? p.onAccent : p.ink),
                    ),
                  ),
                ),
              ),
          ],
        ),
        YfPrimaryButton(label: w('Keep it'), onTap: _keep),
        if (widget.role.isNotEmpty)
          YfQuietButton(
            label: w('Another place'),
            icon: Ph.mapPin,
            onTap: () async {
              final yours = ref.read(yourPlaces), nav = Navigator.of(context), page = nav.context;
              leave(context);
              final s = await Search.pick(
                page,
                title: widget.role == 'home' ? w('Where is home?') : w('Where do you work?'),
              );
              if (s != null) await yours.role(s, widget.role);
            },
          ),
        if (_old != null)
          YfQuietButton(
            label: w('Take it off this list'),
            danger: true,
            onTap: () {
              ref.read(yourPlaces).set(widget.spot, {
                'own': '',
                'role': null,
                'from': null,
                'to': null,
                'days': null,
              }).ignore();
              leave(context);
            },
          ),
      ],
    );
  }
}
