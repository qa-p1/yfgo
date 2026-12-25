import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/guide.dart';
import '../core/bridge/api/route.dart';
import '../core/settings.dart';
import '../core/ui/turns.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../map/looks/way_colours.dart';
import 'guide_service.dart';

/// The next turn: a big arrow, the distance, the street, and what stands at the corner. Always on top, always in the accent.
class TurnCard extends ConsumerWidget {
  const TurnCard({super.key, required this.view, this.large = false, this.onTap});
  final GuideView view;

  /// For the screen in the car.
  final bool large;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), n = view.now;
    final step = n?.turn.step ?? view.way.steps.first;
    final metres = n?.turn.metres ?? 0;
    final last = step.act == YfAct.arrive || step.act == YfAct.stop;
    final street = last
        ? (step.act == YfAct.arrive ? view.going.to.title : (view.stopsLeft.firstOrNull?.title ?? ''))
        : streetOf(step);
    final main = street.isEmpty ? turnWords(step) : street;
    final under = [
      if (street.isNotEmpty) turnWords(step),
      if ((n?.turn.landmark ?? '').isNotEmpty) w('at {place}', {'place': n!.turn.landmark}),
      if (step.toward.isNotEmpty) w('toward {place}', {'place': step.toward}),
    ].join(' ');
    final then = n?.then;
    final soon = then != null && then.metres - metres < 160 && metres < 400;
    final on = p.onAccent;
    return YfPress(
      onTap: onTap,
      radius: large ? 30 : 26,
      color: p.accent,
      label: '${m.way(metres)}, $main, $under',
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.fromLTRB(large ? 22 : 18, 14, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(
                spacing: large ? 22 : 16,
                children: [
                  RoundTurn(step: step, size: large ? 84 : 50, colour: on),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (n != null)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              metres < 12 ? w('Now') : m.way(metres),
                              style: (large ? YfType.big : YfType.headline).copyWith(color: on),
                              maxLines: 1,
                            ),
                          ),
                        Text(
                          main,
                          maxLines: large ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: (large ? YfType.headline : YfType.title).copyWith(color: on),
                        ),
                        if (under.isNotEmpty)
                          Text(
                            under,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (large ? YfType.title : YfType.caption).copyWith(color: on.withValues(alpha: 0.9)),
                          ),
                      ],
                    ),
                  ),
                  if (soon)
                    Column(
                      spacing: 2,
                      children: [
                        Text(w('then'), style: YfType.caption.copyWith(color: on)),
                        RoundTurn(step: then.step, size: large ? 40 : 26, colour: on),
                      ],
                    ),
                ],
              ),
              if (n != null && n.lanes.isNotEmpty) Lanes(n.lanes, large: large),
            ],
          ),
        ),
      ),
    );
  }
}

/// The arrow of a turn. A roundabout has the number of its exit in the middle.
class RoundTurn extends StatelessWidget {
  const RoundTurn({super.key, required this.step, required this.size, required this.colour});
  final YfStep step;
  final double size;
  final Color colour;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Icon(turnIcon(step.act), size: size, color: colour),
        if (step.act == YfAct.roundabout && step.exit > 0)
          Text(
            '${step.exit}',
            style: YfType.number.copyWith(color: colour, fontSize: size * 0.32),
          ),
      ],
    ),
  );
}

/// The lanes before a crossing. Those that go your way are bright.
class Lanes extends StatelessWidget {
  const Lanes(this.lanes, {super.key, this.large = false});
  final List<YfLane> lanes;
  final bool large;

  static IconData _icon(YfArrow a) => switch (a) {
    YfArrow.sharpLeft || YfArrow.left => Ph.arrowBendUpLeft,
    YfArrow.slightLeft => Ph.arrowUpLeft,
    YfArrow.slightRight => Ph.arrowUpRight,
    YfArrow.right || YfArrow.sharpRight => Ph.arrowBendUpRight,
    YfArrow.reverse => Ph.arrowUUpLeft,
    YfArrow.through || YfArrow.none => Ph.arrowUp,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.yf, size = large ? 34.0 : 22.0;
    final good = [
      for (final (i, l) in lanes.indexed)
        if (l.good) '${i + 1}',
    ];
    return Semantics(
      label: w('Lanes for you, from the left: {n} of {all}', {'n': good.join(', '), 'all': lanes.length}),
      child: Row(
        spacing: 6,
        children: [
          for (final l in lanes)
            Expanded(
              child: Container(
                height: size + 14,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: l.good ? p.onAccent : p.onAccent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(YfRadii.badge),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final a in l.arrows.isEmpty ? const [YfArrow.through] : l.arrows.take(2))
                      Icon(_icon(a), size: size, color: l.good ? p.accent : p.onAccent.withValues(alpha: 0.75)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Your speed, with the limit as a sign beside it. It turns red above the limit.
class SpeedCard extends StatelessWidget {
  const SpeedCard({super.key, required this.now, required this.amounts, this.large = false});
  final YfNow now;
  final Amounts amounts;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final p = context.yf, over = now.tooFast, size = large ? 96.0 : 66.0;
    final limit = now.limit, speed = math.max(0, now.speed) / 3.6;
    return Semantics(
      label: [
        '${amounts.speed(speed)} ${amounts.speedWord}',
        if (limit != null) w('the limit is {n}', {'n': amounts.speed(limit / 3.6)}),
        if (over) w('too fast'),
      ].join(', '),
      excludeSemantics: true,
      child: SizedBox(
        width: size + 30,
        height: size + 26,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              bottom: 0,
              child: FloatingCard(
                radius: 20,
                child: AnimatedContainer(
                  duration: YfMotion.quick,
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: over ? signRed : p.surface,
                    borderRadius: BorderRadius.circular(large ? 26 : 20),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        amounts.speed(speed),
                        style: YfType.heading.copyWith(color: over ? signWhite : p.ink, fontSize: large ? 38 : 24),
                      ),
                      Text(amounts.speedWord, style: YfType.small.copyWith(color: over ? signWhite : p.inkSoft)),
                    ],
                  ),
                ),
              ),
            ),
            if (limit != null)
              Positioned(
                right: 0,
                top: 0,
                child: LimitSign(amounts.speed(limit / 3.6), usual: now.limitIsUsual, size: large ? 56 : 42),
              ),
          ],
        ),
      ),
    );
  }
}

/// The round sign of a limit. Where no sign is mapped the ring is grey: it is only what is usual in this country.
class LimitSign extends StatelessWidget {
  const LimitSign(this.text, {super.key, this.usual = false, this.size = 42});
  final String text;
  final bool usual;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: signWhite,
      shape: BoxShape.circle,
      border: Border.all(color: usual ? context.yf.inkFaint : signRed, width: size * 0.115),
    ),
    child: Padding(
      padding: EdgeInsets.all(size * 0.06),
      child: FittedBox(
        child: Text(
          text,
          style: YfType.number.copyWith(color: signText, fontSize: size * 0.4),
        ),
      ),
    ),
  );
}

/// What lies ahead, in the yellow of the signs.
class AlertPill extends StatelessWidget {
  const AlertPill(this.alert, {super.key, required this.amounts, this.large = false});
  final YfAlert alert;
  final Amounts amounts;
  final bool large;

  /// The first one that is near enough to matter: a camera early, people on the street only when they can be seen.
  static YfAlert? next(List<YfAlert> l) => l.where((a) => a.metres <= _early(a.kind)).firstOrNull;

  static double _early(YfAlertKind k) => switch (k) {
    YfAlertKind.camera => 600,
    YfAlertKind.railway => 400,
    YfAlertKind.school => 300,
    YfAlertKind.bendLeft || YfAlertKind.bendRight => 250,
    YfAlertKind.bump => 160,
    YfAlertKind.zebra => 70,
  };

  static (IconData, String) of(YfAlertKind k) => switch (k) {
    YfAlertKind.camera => (PhFill.camera, w('Speed camera')),
    YfAlertKind.bump => (PhFill.waveSine, w('Speed bump')),
    YfAlertKind.school => (PhFill.graduationCap, w('School')),
    YfAlertKind.railway => (PhFill.train, w('Railway crossing')),
    YfAlertKind.zebra => (PhFill.personSimpleWalk, w('People cross here')),
    YfAlertKind.bendLeft => (PhFill.arrowBendUpLeft, w('Sharp bend')),
    YfAlertKind.bendRight => (PhFill.arrowBendUpRight, w('Sharp bend')),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, text) = of(alert.kind);
    return NotePill(
      icon: icon,
      text: '$text, ${amounts.way(alert.metres)}',
      colour: signYellow,
      ink: signText,
      large: large,
    );
  }
}

class NotePill extends StatelessWidget {
  const NotePill({super.key, required this.icon, required this.text, this.colour, this.ink, this.large = false});
  final IconData icon;
  final String text;
  final Color? colour, ink;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final p = context.yf, i = ink ?? p.ink;
    return Semantics(
      liveRegion: true,
      child: FloatingCard(
        radius: 16,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: large ? 20 : 14, vertical: large ? 14 : 10),
          decoration: BoxDecoration(color: colour ?? p.surface, borderRadius: BorderRadius.circular(16)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Icon(icon, size: large ? 26 : 19, color: i),
              Flexible(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (large ? YfType.title : YfType.strong).copyWith(color: i),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// You on the way: a flat disc with the arrow, lying on the street as the map is tilted. The map turns under it, so it costs
/// no drawing on the map at all.
class MeSign extends StatelessWidget {
  const MeSign({super.key, this.tilt = 55, this.pale = false});
  final double tilt;

  /// No position now: the place is only worked out.
  final bool pale;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return IgnorePointer(
      child: Semantics(
        label: w('You'),
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.diagonal3Values(1, math.cos(tilt * math.pi / 180) + 0.06, 1),
          child: Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              // The accent is black on a light map and white on a dark one: what lies on it is always its opposite.
              color: p.accent,
              shape: BoxShape.circle,
              border: Border.all(color: p.onAccent, width: 3),
              boxShadow: [
                BoxShadow(color: mirrorBlack.withValues(alpha: 0.3), blurRadius: 14, offset: const Offset(0, 5)),
              ],
            ),
            // The sign points to the upper left. Turned by an eighth it points ahead.
            child: Transform.rotate(
              angle: math.pi / 4,
              child: Icon(
                PhFill.navigationArrow,
                size: 30,
                color: pale ? p.onAccent.withValues(alpha: 0.4) : p.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
