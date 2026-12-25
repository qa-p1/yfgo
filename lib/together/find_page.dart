import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/link/live.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'live_page.dart';

/// "Find each other": an arrow and a distance to somebody who moves too.
class FindPage extends ConsumerStatefulWidget {
  const FindPage({super.key, required this.secret, required this.author});
  final String secret, author;
  @override
  ConsumerState<FindPage> createState() => _FindPageState();
}

class _FindPageState extends ConsumerState<FindPage> with OnMap {
  late final MeNow _me = ref.read(meProvider.notifier);

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
  }

  @override
  void dispose() {
    Future.microtask(() => _me.done(this));
    super.dispose();
  }

  Someone? get _who => ref.read(liveProvider).of(widget.secret).where((x) => x.author == widget.author).firstOrNull;

  @override
  List<String> get overlays => const ['dots', 'lines'];

  @override
  void drawOnMap() {
    final x = _who, me = ref.read(meProvider).at;
    if (x?.at == null) return;
    hands
      ..put(
        'dots',
        collection([
          pointAt(x!.at!, {'c': colourOfPerson(x.author), 'r': 11, 't': x.says}),
        ]),
      )
      ..put(
        'lines',
        collection([
          if (me != null) lineOf([me, x.at!], const {'w': 3}),
        ]),
      )
      ..fit([x.at!, ?me], most: 17.5);
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(liveProvider, (_, _) => redraw())
      ..listen(meProvider.select((m) => m.at), (_, _) => redraw());
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider);
    ref.watch(liveProvider);
    final x = _who, at = me.at, to = x?.at;
    if (x == null || to == null || at == null) {
      return MapPage(
        head: PageTop(w('Find each other')),
        children: [
          CalmCard(
            at == null ? w('yfgo does not know where you are.') : w('Nobody shares here now.'),
            icon: Ph.usersThree,
          ),
        ],
      );
    }
    final far = metresBetween(at, to), way = bearingTo(at, to);
    final look = me.compass >= 0 ? me.compass : (me.here?.heading ?? 0);
    final off = x.off + (me.here?.off ?? 0);
    return MapPage(
      head: PageTop(x.says),
      children: [
        Semantics(
          liveRegion: true,
          child: Column(
            spacing: 10,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: _near(way - look)),
                duration: const Duration(milliseconds: 220),
                builder: (_, t, child) => Transform.rotate(angle: t * 3.14159265 / 180, child: child),
                child: Icon(PhFill.navigationArrow, size: 120, color: p.accent),
              ),
              Text(
                far < off.clamp(8, 25) ? w('Look around') : a.way(far),
                style: YfType.headline.copyWith(color: p.ink, fontSize: 44),
              ),
              Text(
                [
                  if (off > 12) w('exact to {way}', {'way': a.way(off)}),
                  Clock.unix - x.when < 20 ? w('now') : w('{t} ago', {'t': a.time((Clock.unix - x.when).toDouble())}),
                ].join(', '),
                style: YfType.body.copyWith(color: x.old ? p.warn : p.inkSoft),
              ),
            ],
          ),
        ),
      ],
    );
  }

  double _turned = 0;

  /// The short way round, so that the arrow never spins over north.
  double _near(double to) => _turned += (to - _turned + 540) % 360 - 180;
}
