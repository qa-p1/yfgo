import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/link/live.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../search/search.dart';

/// "Meet me here": a place, a time, and a link. Everybody sees who is late.
class MeetPage extends ConsumerStatefulWidget {
  const MeetPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<MeetPage> createState() => _MeetPageState();
}

class _MeetPageState extends ConsumerState<MeetPage> with OnMap {
  late Spot? _spot = widget.spot;

  /// The next full half hour that leaves some time to come.
  late DateTime _at = moment((Clock.unix + 45 * 60) ~/ 1800 * 1800 + 1800);
  final _title = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  void drawOnMap() {
    final s = _spot;
    if (s == null) return;
    hands
      ..mark([Pin(s.at, icon: 'flag', text: s.title, spot: s)])
      ..fly(s.at, zoom: 15.5);
  }

  int get _unix => _at.millisecondsSinceEpoch ~/ 1000;

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), s = _spot;
    return MapPage(
      head: PageTop(w('Meet somewhere')),
      children: [
        YfCard.rows([
          YfRow(
            icon: Ph.mapPin,
            title: s?.title ?? w('Where?'),
            detail: s == null ? w('Search, or tap a place') : null,
            onTap: () async {
              final x = await Search.pick(context, title: w('Where do you meet?'));
              if (x == null || !mounted) return;
              setState(() => _spot = x);
              redraw();
            },
          ),
          YfRow(
            icon: Ph.calendar,
            title: a.day(_unix),
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _at,
                firstDate: moment(Clock.unix),
                lastDate: moment(Clock.unix + 6 * 86400),
              );
              if (d != null && mounted) setState(() => _at = DateTime(d.year, d.month, d.day, _at.hour, _at.minute));
            },
          ),
          YfRow(
            icon: Ph.clock,
            title: a.hour(_unix),
            onTap: () async {
              final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
              if (t != null && mounted) {
                setState(() => _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute));
              }
            },
          ),
        ]),
        YfField(
          controller: _title,
          hint: w('What for? Lunch'),
          icon: Ph.pencilSimple,
          onPage: true,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        YfPrimaryButton(
          label: w('Make a link'),
          icon: Ph.shareNetwork,
          onTap: s == null || _unix < Clock.unix
              ? null
              : () async {
                  FocusScope.of(context).unfocus();
                  final ok = await ref.read(meProvider.notifier).ask() == NoHere.none;
                  if (!context.mounted) return;
                  final r = ref
                      .read(liveProvider.notifier)
                      .start(
                        time: Duration(seconds: _unix - Clock.unix + 2 * 3600),
                        what: RoomFor.meet,
                        title: _title.text.trim(),
                        spot: s,
                        at: _unix,
                        shows: ok,
                      );
                  context.pushReplacement('/live', extra: r.secret);
                },
        ),
        Text(
          w(
            'Whoever opens the link sees the place and the time, and how far each one still is. It ends two hours after.',
          ),
          style: YfType.caption.copyWith(color: context.yf.inkSoft),
        ),
      ],
    );
  }
}
