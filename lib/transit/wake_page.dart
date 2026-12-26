import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import '../search/search.dart';
import '../world/rides.dart';
import 'riding.dart';

/// "Where do you get off?" For somebody who sits in the train already.
class WakePage extends ConsumerStatefulWidget {
  const WakePage({super.key, this.to});
  final Spot? to;
  @override
  ConsumerState<WakePage> createState() => _WakePageState();
}

class _WakePageState extends ConsumerState<WakePage> {
  final _latest = Latest();
  late Spot? _to = widget.to;
  List<Spot> _near = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _stations();
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  /// Stations that may be meant: those of the saved timetable that are neither here nor far away.
  Future<void> _stations() async {
    final at = ref.read(meProvider).at, t = await ref.sure(timesProvider.future);
    if (at == null || t == null) return;
    final l = await t.around(at: at, metres: 12000);
    if (!mounted) return;
    setState(() {
      _near = [
        for (final s in l)
          if (s.metres > 1200) Spot(at: (s.lon, s.lat), name: s.name, kind: 'metro', source: 'gtfs'),
      ].take(12).toList();
    });
  }

  Future<void> _go() async {
    final to = _to, at = ref.read(meProvider).at;
    if (to == null) return;
    if (at == null && await ref.read(meProvider.notifier).ask() != NoHere.none) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final n = ref.read(ridingProvider.notifier), me = ref.read(meProvider).at ?? at;
    Ride? ride;
    try {
      final f = ref.read(rideFinderProvider);
      if (me != null) ride = (await _latest((stop) => f.find(f.ask(me, to.at), stop))).firstOrNull;
      // A ride that ends elsewhere would wake at the wrong place.
      if (ride != null && metresBetween(ride.rides.last.stops.last.at, to.at) > 500) ride = null;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) return;
    }
    ride == null ? await n.wakeAt(to) : await n.start(ride, to);
    if (!mounted) return;
    setState(() => _busy = false);
    context.pushReplacement('/ride');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, to = _to;
    return MapPage(
      head: PageTop(w('Wake me before my stop')),
      bottom: to == null ? null : YfPrimaryButton(label: w('Wake me there'), icon: Ph.bell, busy: _busy, onTap: _go),
      children: [
        Text(w('Where do you get off?'), style: YfType.headline.copyWith(color: p.ink)),
        if (_near.isNotEmpty)
          YfChips<Spot>(
            value: to,
            choices: [for (final s in _near) YfChoice(s, s.name)],
            onChanged: (s) => setState(() => _to = s),
          ),
        YfCard(
          child: YfRow(
            icon: Ph.magnifyingGlass,
            title: to == null || _near.contains(to) ? w('Another stop or place') : to.title,
            onTap: () async {
              final s = await Search.pick(context, title: w('Where do you get off?'));
              if (s != null && mounted) setState(() => _to = s);
            },
          ),
        ),
        YfCard.rows([
          YfRow(
            icon: Ph.wifiSlash,
            title: w('Works in tunnels'),
            detail: w('There it counts the time since the last stop, where there is a timetable'),
          ),
          YfRow(
            icon: Ph.headphones,
            title: w('Also in your headphones'),
            detail: w('A sound, a knock, and a notice on the lock screen and the watch'),
          ),
        ]),
      ],
    );
  }
}
