import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/db/db.dart' show Table, dbProvider;
import '../core/leave.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../map/ui/place_row.dart';
import '../search/search.dart';
import 'remind.dart';

/// All reminders by place, and a new one.
class RemindPage extends ConsumerWidget {
  const RemindPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(remindersProvider), data = ref.read(dbProvider);
    return MapPage(
      head: PageTop(w('Remind me at a place')),
      bottom: YfPrimaryButton(label: w('New reminder'), icon: Ph.plus, onTap: () => context.push('/remind/new')),
      children: [
        if (l.isEmpty)
          CalmCard(
            w('Nothing to remember yet.'),
            icon: Ph.bell,
            detail: w('“When I pass a pharmacy, remind me of plasters.” Say what and where, and yfgo tells you there.'),
          )
        else
          RowsCard([
            for (final r in l)
              PlainRow(
                lead: KindBadge(r.spot?.kind ?? r.kind),
                title: PlainRow.titleText(context, r.words),
                under: PlainRow.underText(
                  context,
                  [r.where, if (!r.on && r.last > 0) w('done') else if (r.again) w('every time')].join(', '),
                ),
                trailing: YfSwitch(
                  value: r.on,
                  onChanged: (v) => data
                      .put(Table.alerts, {...r.row.body, 'on': v, 'last': v ? 0 : r.last}, id: r.id, undo: false)
                      .ignore(),
                ),
                onTap: () => context.push('/remind/new', extra: r.id),
              ),
          ]),
        if (ref.watch(meProvider.select((m) => m.no)) != NoHere.none)
          CalmCard(
            w('yfgo needs to know where you are for this.'),
            icon: Ph.gpsSlash,
            action: w('Use my location'),
            onAction: () => ref.read(meProvider.notifier).ask(),
          ),
      ],
    );
  }
}

/// Kinds that people are reminded at most.
const remindKinds = [
  'pharmacy',
  'supermarket',
  'atm',
  'post_office',
  'hardware',
  'fuel',
  'bakery',
  'market',
  'laundry',
];

class NewReminderPage extends ConsumerStatefulWidget {
  const NewReminderPage({super.key, this.id, this.spot});
  final String? id;
  final Spot? spot;
  @override
  ConsumerState<NewReminderPage> createState() => _NewReminderPageState();
}

class _NewReminderPageState extends ConsumerState<NewReminderPage> with Once {
  final _words = TextEditingController();
  late Spot? _spot = widget.spot;
  String _kind = 'pharmacy';
  double _near = 150;
  bool _again = false;

  @override
  void initState() {
    super.initState();
    final r = ref.read(remindersProvider).where((r) => r.id == widget.id).firstOrNull;
    if (r == null) return;
    _words.text = r.words;
    _spot = r.spot;
    if (r.kind.isNotEmpty) _kind = r.kind;
    _near = r.near;
    _again = r.again;
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _keep() => once(() async {
    final out = leaver(context), s = _spot, me = ref.read(meProvider.notifier);
    await ref.read(dbProvider).put(Table.alerts, {
      'is': 'remind',
      'words': _words.text.trim().isEmpty ? w('You wanted to stop here') : _words.text.trim(),
      if (s != null) 'spot': s.toJson() else 'kind': _kind,
      'near': _near,
      'again': _again,
      'on': true,
    }, id: widget.id);
    await Tell.ask();
    if (!mounted) return;
    if (ref.read(meProvider).no != NoHere.none) await me.ask();
    out();
  });

  Future<void> _remove() => once(() async {
    final data = ref.read(dbProvider), out = leaver(context), page = Navigator.of(context).context;
    await data.remove(Table.alerts, widget.id!);
    out();
    if (page.mounted) {
      showYfToast(page, w('Removed.'), action: w('Undo'), onAction: () => data.undo());
    }
  });

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), s = _spot;
    return MapPage(
      head: PageTop(
        widget.id == null ? w('New reminder') : w('Change the reminder'),
        actions: [
          if (widget.id != null) YfIconButton(icon: Ph.trash, label: w('Remove this reminder'), onTap: _remove),
        ],
      ),
      bottom: YfPrimaryButton(label: w('Remind me'), icon: Ph.bell, onTap: _keep),
      children: [
        YfField(controller: _words, onPage: true, hint: w('Plasters, and the parcel'), autofocus: widget.id == null),
        YfSection(w('When I pass')),
        if (s == null)
          YfChips<String>(
            value: _kind,
            choices: [
              for (final k in {...remindKinds.where((k) => Kinds.of(k).id == k), _kind})
                YfChoice(k, Kinds.of(k).title, icon: Kinds.of(k).icon),
            ],
            onChanged: (k) => setState(() => _kind = k),
          ),
        YfCard.rows([
          YfRow(
            icon: s == null ? Ph.mapPin : PhFill.mapPin,
            title: s == null ? w('One place') : titleOf(s),
            detail: s == null ? w('Search it, or choose it on the map') : w('Only there'),
            trailing: s == null
                ? null
                : YfIconButton(icon: Ph.x, label: w('Any place again'), onTap: () => setState(() => _spot = null)),
            onTap: () async {
              final x = await Search.pick(context, title: w('Where should I remind you?'));
              if (x != null && mounted) setState(() => _spot = x);
            },
          ),
        ]),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(w('How close'), style: YfType.strong.copyWith(color: p.ink)),
              YfSegmented<double>(
                values: const [50, 150, 400],
                labels: [m.way(50), m.way(150), m.way(400)],
                value: _near,
                onChanged: (v) => setState(() => _near = v),
              ),
              YfSwitchRow(
                icon: Ph.repeat,
                title: w('Every time'),
                detail: w('Not only once, but at most every few hours'),
                value: _again,
                onChanged: (v) => setState(() => _again = v),
              ),
            ],
          ),
        ),
        Text(
          w('yfgo looks where you are now and then for this, also with the screen off. It stays on this device.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
