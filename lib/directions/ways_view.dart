import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/garage.dart';
import '../core/settings.dart';
import '../core/steps.dart';
import '../core/words/amounts.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../world/ride_view.dart';
import '../world/rides.dart';
import '../world/ways.dart';
import 'trip.dart';
import 'words.dart';

/// The five kinds of travel with their times. All times are seen before the tap.
class TravelRow extends StatelessWidget {
  const TravelRow({super.key, required this.trip, required this.onTap});
  final TripView trip;
  final ValueChanged<Travel> onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return Consumer(
      builder: (context, ref, _) {
        final m = ref.watch(amountsProvider), foot = ref.watch(onFootProvider);
        return Row(
          spacing: 6,
          children: [
            for (final t in Travel.values)
              Expanded(
                child: () {
                  final f = trip.found[t] ?? const Found(busy: true), on = trip.travel == t, s = f.seconds;
                  final way = f.ways.firstOrNull;
                  final text = s != null
                      ? (t == Travel.walk && way != null ? foot.long(way.metres, s) : m.time(s))
                      : (f.busy ? '' : w('none'));
                  return YfPress(
                    onTap: () => onTap(t),
                    selected: on,
                    label: '${travelName(t)}, ${text.isEmpty ? w('looking') : text}',
                    radius: YfRadii.quiet,
                    color: on ? p.accent : p.surface,
                    child: ExcludeSemantics(
                      child: SizedBox(
                        height: 58,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 3,
                          children: [
                            Icon(travelIcon(t, on: on), size: 22, color: on ? p.onAccent : p.ink),
                            SizedBox(
                              height: 17,
                              child: text.isEmpty
                                  ? Center(child: Shape(width: 34, height: 9, onAccent: on))
                                  : Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          text,
                                          maxLines: 1,
                                          style: YfType.numberSmall
                                              .weight(640)
                                              .copyWith(color: on ? p.onAccent : (s == null ? p.inkSoft : p.ink)),
                                        ),
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }(),
              ),
          ],
        );
      },
    );
  }
}

/// The shape of what comes, while it is looked for.
class Shape extends StatelessWidget {
  const Shape({super.key, this.width, this.height = 14, this.onAccent = false});
  final double? width;
  final double height;
  final bool onAccent;
  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: onAccent ? context.yf.onAccent.withValues(alpha: 0.4) : context.yf.line,
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );
}

/// A card that can be chosen. The chosen one has a line around it in the accent colour.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({super.key, required this.on, required this.onTap, required this.lead, required this.child});
  final bool on;
  final VoidCallback onTap;
  final Widget lead, child;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return YfPress(
      onTap: onTap,
      selected: on,
      radius: YfRadii.card,
      color: p.surface,
      child: Container(
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(YfRadii.card),
          border: Border.all(color: on ? p.accent : Colors.transparent, width: 2),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          spacing: 14,
          children: [
            ConstrainedBox(constraints: const BoxConstraints(minWidth: 64), child: lead),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// "16 min", the number large.
class BigTime extends StatelessWidget {
  const BigTime(this.seconds, {super.key});
  final double seconds;
  @override
  Widget build(BuildContext context) => Consumer(
    builder: (context, ref, _) {
      final p = context.yf, minutes = (seconds / 60).round().clamp(1, 1 << 30);
      if (minutes < 60) {
        return Text.rich(
          TextSpan(
            text: '$minutes',
            style: YfType.heading.copyWith(color: p.ink, fontSize: 24),
            children: [
              TextSpan(
                text: ' ${w('min')}',
                style: YfType.caption.weight(620).copyWith(color: p.ink),
              ),
            ],
          ),
        );
      }
      return Text(ref.watch(amountsProvider).time(seconds), style: YfType.title.copyWith(color: p.ink));
    },
  );
}

/// What a way costs, in a few words. What is only guessed is called "about", and what is not known is not said.
String costWords(YfWayAbout a, YfCost? c, MyVehicle v, Money money, Amounts m) {
  switch (travelOf(a.by)) {
    case Travel.walk || Travel.bike:
      return w('about {n} kcal', {'n': m.number(burnt(a) < 10 ? burnt(a) : (burnt(a) / 5).round() * 5)});
    case Travel.metro:
      return '';
    case Travel.car || Travel.moto:
      if (c == null) return '';
      final all = c.fuelMoney;
      if (all != null) {
        final sum = c.sum;
        return c.toll && c.tollMoney == null
            ? w('{price} and toll', {'price': money.say(sum, m)})
            : (c.tollMoney != null || c.parking != null
                  ? w('{price} in all', {'price': money.say(sum, m)})
                  : w('{price} {fuel}', {'price': money.say(all, m), 'fuel': v.electric ? w('charge') : w('fuel')}));
      }
      final fuel = c.fuel;
      if (fuel == null) return c.toll ? w('with toll') : '';
      final text = w('about {n} {unit}', {'n': m.number(fuel, fuel < 10 ? 1 : 0), 'unit': fuelUnit(v.fuel)});
      return c.toll ? '$text, ${w('toll')}' : text;
  }
}

class WayCard extends ConsumerWidget {
  const WayCard({super.key, required this.way, required this.on, required this.onTap, this.name});
  final Way way;
  final bool on;
  final VoidCallback onTap;

  /// Another name than the one for its reason.
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = way.about, m = ref.watch(amountsProvider);
    final motor = way.travel == Travel.car || way.travel == Travel.moto;
    final v = ref.watch(vehicleProvider(a.by));
    final cost = motor ? way.core.price(vehicle: v.core, prices: ref.watch(pricesProvider(v.fuel))) : null;
    final price = costWords(a, cost, v, ref.watch(moneyProvider), m);
    final foot = ref.watch(onFootProvider);
    final more = [
      if (way.travel == Travel.walk && !foot.plain) m.time(a.seconds),
      if (a.climb >= 15) w('{height} up', {'height': m.height(a.climb)}),
      if (!motor && way.from.isEmpty) breathShort(breath(a)),
    ];
    return ChoiceCard(
      on: on,
      onTap: onTap,
      lead: way.travel == Travel.walk && !foot.plain
          ? SizedBox(
              width: 92,
              child: Text(foot.long(a.metres, a.seconds), style: YfType.strong.copyWith(color: p.ink)),
            )
          : BigTime(a.seconds),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text.rich(
            TextSpan(
              text: name ?? wayName(a),
              style: YfType.strong.copyWith(color: p.ink),
              children: [
                TextSpan(
                  text: '  ${[m.way(a.metres), if (price.isNotEmpty) price].join(', ')}',
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
              ],
            ),
          ),
          if (name == null) Text(wayWhy(a, m), style: YfType.caption.copyWith(color: p.inkSoft)),
          if (more.isNotEmpty) Text(large(more.join(', ')), style: YfType.caption.copyWith(color: p.inkSoft)),
          // What the map does not know is said, and not hidden behind a promise.
          if (on && (a.by == YfBy.wheels || a.wish == YfWish.noSteps) && a.unknownKerbs > 0)
            Text(
              wn(
                a.unknownKerbs,
                'At {n} crossing nobody wrote down how high the kerb is',
                'At {n} crossings nobody wrote down how high the kerbs are',
              ),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          if (on && a.wish == YfWish.lit && a.unknownLightMetres > 60)
            Text(
              w('For {way} of it nobody wrote down whether there is light', {'way': m.way(a.unknownLightMetres)}),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
        ],
      ),
    );
  }
}

class RideCard extends ConsumerWidget {
  const RideCard({super.key, required this.ride, required this.on, required this.onTap});
  final Ride ride;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), r = ride;
    final first = r.rides.firstOrNull;
    final facts = [
      r.changes == 0 ? w('No change') : wn(r.changes, '{n} change', '{n} changes'),
      r.walkMetres < 20 ? w('no walking') : w('{way} on foot', {'way': m.way(r.walkMetres)}),
      if (r.price case final v?) w('about {price}', {'price': Money(r.currency).say(v, m)}),
    ];
    return ChoiceCard(
      on: on,
      onTap: onTap,
      lead: BigTime(r.seconds.toDouble()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            r.guessed
                ? w('Every few minutes')
                : r.rough
                ? w('About every {n} min', {'n': first?.about ?? 0})
                : '${m.hour(r.leave)} ${w('to')} ${m.hour(r.arrive)}',
            style: YfType.strong.copyWith(color: p.ink),
          ),
          Text(large(facts.join(', ')), style: YfType.caption.copyWith(color: p.inkSoft)),
          if (r.cancelled)
            Text(w('One part is cancelled'), style: YfType.caption.weight(620).copyWith(color: p.warn))
          else if (first != null && first.late >= 60)
            Text(
              w('{n} min late', {'n': (first.late / 60).round()}),
              style: YfType.caption.weight(620).copyWith(color: p.warn),
            )
          else if (r.live)
            Text(w('On time, live'), style: YfType.caption.weight(620).copyWith(color: p.accentText)),
          Padding(padding: const EdgeInsets.only(top: 2), child: RideParts(r)),
          if (r.rides.any((x) => x.last))
            Text(w('The last one today'), style: YfType.caption.weight(620).copyWith(color: p.warn)),
        ],
      ),
    );
  }
}

/// All five kinds with time, cost, climb and air, for comparing.
class SideBySide extends ConsumerWidget {
  const SideBySide({super.key, required this.trip, required this.onTap});
  final TripView trip;
  final ValueChanged<Travel> onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), money = ref.watch(moneyProvider);
    final rows = <Widget>[];
    for (final t in Travel.values) {
      final f = trip.found[t], way = f?.ways.firstOrNull, ride = f?.rides.firstOrNull;
      if (way == null && ride == null) continue;
      final facts = <String>[];
      if (way != null) {
        final v = ref.watch(vehicleProvider(way.about.by));
        final motor = t == Travel.car || t == Travel.moto;
        final c = motor ? way.core.price(vehicle: v.core, prices: ref.watch(pricesProvider(v.fuel))) : null;
        facts.addAll([
          costWords(way.about, c, v, money, m),
          if (way.about.climb >= 1) w('{height} up', {'height': m.height(way.about.climb)}),
          if (way.from.isEmpty) breathShort(breath(way.about)),
        ]);
      } else {
        facts.addAll([
          ride!.price == null
              ? w('the fare is not public')
              : w('about {price}', {'price': Money(ride.currency).say(ride.price!, m)}),
          ride.walkMetres < 20 ? w('no walking') : w('{way} on foot', {'way': m.way(ride.walkMetres)}),
        ]);
      }
      rows.add(
        YfRow(
          icon: travelIcon(t),
          title: '${travelName(t)}, ${m.time(f!.seconds!)}',
          detail: large(facts.where((x) => x.isNotEmpty).join(', ')),
          onTap: t == trip.travel ? null : () => onTap(t),
          trailing: t == trip.travel ? Icon(Ph.check, size: 18, color: p.accent, semanticLabel: w('chosen')) : null,
        ),
      );
    }
    if (rows.length < 2) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: YfSpace.cards,
      children: [YfSection(w('Side by side')), YfCard.rows(rows, gap: 4)],
    );
  }
}
