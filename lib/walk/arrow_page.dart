import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/knock.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/steps.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';

/// Seconds between two knocks: slow while one looks away, quick when one looks the right way.
double knockEvery(double off) => 0.45 + 2.2 * (off.abs() / 180);

/// No route, only where it is and how far, for wandering.
class ArrowPage extends ConsumerStatefulWidget {
  const ArrowPage({super.key, required this.to});
  final Spot to;
  @override
  ConsumerState<ArrowPage> createState() => _ArrowPageState();
}

class _ArrowPageState extends ConsumerState<ArrowPage> with OnMap {
  static const _knock = Setting('walk.arrow.knock', true);
  late final MeNow _me = ref.read(meProvider.notifier);
  Timer? _next;
  bool _there = false;

  @override
  void initState() {
    super.initState();
    _me.need(this, Need.move);
    _beat();
  }

  @override
  void dispose() {
    _next?.cancel();
    _me.done(this);
    super.dispose();
  }

  /// Where the person looks: the compass, else the direction they walk in. Null when nobody knows.
  static double? look(Me m) => m.compass >= 0
      ? m.compass
      : (m.here?.heading ?? -1) >= 0
      ? m.here!.heading
      : null;

  void _beat() {
    final m = ref.read(meProvider), h = look(m), at = m.at;
    var wait = 1.0;
    if (onTop && h != null && at != null && ref.read(settingsProvider.notifier).get(_knock)) {
      final d = metresBetween(at, widget.to.at);
      if (d < 20) {
        if (!_there) Knock.long();
        _there = true;
      } else {
        _there = d < 40 && _there;
        final off = (bearingTo(at, widget.to.at) - h + 540) % 360 - 180;
        // Far off the direction it is quiet: a pocket that always knocks says nothing.
        if (off.abs() < 60) Knock.left();
        wait = knockEvery(off);
      }
    }
    _next = Timer(Duration(milliseconds: (wait * 1000).round()), _beat);
  }

  @override
  List<String> get overlays => const ['lines', 'pins'];

  @override
  void drawOnMap() {
    final me = ref.read(meProvider).at;
    hands.mark([Pin(widget.to.at, icon: 'flag', id: 'to', order: 99, text: widget.to.title)]);
    if (me == null) {
      hands.fly(widget.to.at, zoom: 15);
      return;
    }
    hands
      ..put(
        'lines',
        collection([
          lineOf([me, widget.to.at], {'w': 3}),
        ]),
      )
      ..fit([me, widget.to.at]);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.at), (a, b) {
      if (a == null || b == null) return redraw();
      if (onTop)
        hands.put(
          'lines',
          collection([
            lineOf([b, widget.to.at], {'w': 3}),
          ]),
        );
    });
    final p = context.yf, me = ref.watch(meProvider), at = me.at, foot = ref.watch(onFootProvider);
    final h = look(me);
    if (at == null) {
      return MapPage(
        head: PageTop(w('Just an arrow')),
        children: [
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where are you?'),
            detail: w('The arrow points from where you are.'),
            action: YfPrimaryButton(label: w('Use my location'), icon: Ph.crosshair, onTap: _me.ask),
          ),
        ],
      );
    }
    final b = bearingTo(at, widget.to.at), d = metresBetween(at, widget.to.at), off = (b - (h ?? 0) + 540) % 360 - 180;
    final said = d < 20
        ? w('You are there')
        : h == null
        ? w('Up on the screen is north.')
        : off.abs() < 20
        ? w('Straight ahead')
        : off.abs() > 150
        ? w('Behind you')
        : off < 0
        ? w('To your left')
        : w('To your right');
    return MapPage(
      head: PageTop(w('Just an arrow')),
      children: [
        Semantics(
          liveRegion: true,
          label: '$said, ${foot.way(d)}, ${widget.to.title}',
          excludeSemantics: true,
          child: Column(
            children: [
              AnimatedRotation(
                // The short way around.
                turns: _turns(off) / 360,
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
                child: Transform.rotate(
                  angle: math.pi / 4,
                  child: Icon(PhFill.navigationArrow, size: 128, color: p.accent),
                ),
              ),
              const SizedBox(height: 10),
              Text(foot.way(d), style: YfType.big.copyWith(color: p.ink)),
              Text(
                widget.to.title,
                style: YfType.strong.copyWith(color: p.ink),
                textAlign: TextAlign.center,
              ),
              Text(said, style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
        ),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.vibrate,
            title: w('Knock while I look the right way'),
            detail: w('The better the direction, the quicker'),
            value: ref.watch(setting(_knock)),
            onChanged: (x) => ref.read(settingsProvider.notifier).put(_knock, x),
          ),
        ]),
      ],
    );
  }

  double _shown = 0;
  double _turns(double off) => _shown += (off - _shown + 540) % 360 - 180;
}
