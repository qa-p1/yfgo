import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/db/db.dart' show Table, rowsProvider;
import '../core/garage.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/climb_painter.dart';
import '../core/words/amounts.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'book.dart';

IconData vehicleIcon(YfVehicleKind k) => switch (k) {
  YfVehicleKind.car => Ph.car,
  YfVehicleKind.van => Ph.van,
  YfVehicleKind.truck => Ph.truck,
  YfVehicleKind.bus => Ph.bus,
  YfVehicleKind.rickshaw => Ph.taxi,
  YfVehicleKind.caravan => Ph.truckTrailer,
  YfVehicleKind.motorbike => Ph.motorcycle,
};

/// Whether the limits of streets are saved here: height, width, length and weight.
final limitsKnown = FutureProvider.autoDispose<bool>(
  (ref) async => (await ref.watch(engineProvider.future)).roads?.knowsLimits() ?? false,
);

/// The vehicle that is looked at. Null is the one that is driven now.
final _seen = NotifierProvider.autoDispose<_Seen, String?>(_Seen.new);

class _Seen extends Notifier<String?> {
  @override
  String? build() => null;
  void now(String? id) => state = id;
}

/// Your vehicles: what each uses, how large it is, its next service, and the fuel book.
class GaragePage extends ConsumerWidget {
  const GaragePage({super.key});

  static void drive(WidgetRef ref, MyVehicle v) =>
      ref.read(settingsProvider.notifier).put(v.moto ? motoSetting : carSetting, v.id);

  /// "1.5 m high, 1.7 m wide, 3.5 t", only what is known.
  static String size(MyVehicle v, Amounts m) => large(
    [
      if (v.height > 0) w('{n} m high', {'n': m.number(v.height, 1)}),
      if (v.width > 0) w('{n} m wide', {'n': m.number(v.width, 1)}),
      if (v.length > 0) w('{n} m long', {'n': m.number(v.length, 1)}),
      if (v.weight > 0) w('{n} t', {'n': m.number(v.weight, 1)}),
    ].join(', '),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(garageProvider), m = ref.watch(amountsProvider), money = ref.watch(moneyProvider);
    final p = context.yf;
    if (all.isEmpty) {
      return MapPage(
        head: PageTop(w('Your vehicles')),
        children: [
          YfEmpty(
            icon: Ph.garage,
            title: w('No vehicle yet'),
            detail: w('Add yours, and each way shows what it costs and leaves out streets that are too small.'),
            action: YfPrimaryButton(
              label: w('Add a vehicle'),
              icon: Ph.plus,
              onTap: () => context.push('/garage/edit'),
            ),
          ),
        ],
      );
    }
    final last = ref.watch(settingsProvider.select((s) => Settings.read(s, travelLast)));
    final by = last == Travel.moto.name ? YfBy.motorbike : YfBy.car;
    final seen = ref.watch(_seen);
    final v =
        all.where((x) => x.id == seen).firstOrNull ??
        all.where((x) => x.id == ref.watch(vehicleProvider(by)).id).firstOrNull ??
        all.first;
    final (use, usual) = v.use;
    final price = ref.watch(pricesProvider(v.fuel)).fuel;
    final fills = ref.watch(fillsProvider(v.id));
    final days = v.service == 0 ? null : ((v.service - Clock.unix) / 86400).ceil();
    final known = ref.watch(limitsKnown).value;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          PageTop(
            w('Your vehicles'),
            actions: [
              YfIconButton(icon: Ph.plus, label: w('Add a vehicle'), onTap: () => context.push('/garage/edit')),
            ],
          ),
          YfChips<String>(
            scroll: true,
            value: v.id,
            choices: [for (final x in all) YfChoice(x.id, x.title, icon: vehicleIcon(x.kind))],
            onChanged: (id) {
              ref.read(_seen.notifier).now(id);
              drive(ref, all.firstWhere((x) => x.id == id));
            },
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: v.electric ? w('I just charged') : w('I just filled up'),
        icon: v.electric ? Ph.chargingStation : Ph.gasPump,
        onTap: () => context.push('/garage/fill', extra: v.id),
      ),
      children: [
        YfCard.rows([
          YfRow(
            icon: v.electric ? Ph.lightning : Ph.gasPump,
            title: v.electric || m.miles
                ? w('{n} {unit} for 100 km, {fuel}', {
                    'n': m.number(use, 1),
                    'unit': fuelUnit(v.fuel),
                    'fuel': fuelName(v.fuel).toLowerCase(),
                  })
                : w('{n} km per {unit}, {fuel}', {
                    'n': m.number(100 / use, 0),
                    'unit': v.fuel == YfFuel.gas ? w('kilogram') : w('litre'),
                    'fuel': fuelName(v.fuel).toLowerCase(),
                  }),
            detail: [
              if (usual) w('What such a vehicle usually takes'),
              if (price != null)
                w('about {price} for a kilometre', {'price': money.say(price * use / 100, m)})
              else
                w('no price is set'),
            ].join(', '),
            onTap: () => context.push('/garage/prices'),
          ),
          YfRow(
            icon: Ph.ruler,
            title: v.sized ? size(v, m) : w('No size is set'),
            detail: !v.sized
                ? w('Nothing is kept off it')
                : known == null
                ? ' '
                : known
                ? w('Low bridges and narrow streets are left out')
                : w('Low bridges are not in your saved maps. Look at the signs.'),
            onTap: () => context.push('/garage/edit', extra: v.id),
          ),
          YfRow(
            icon: Ph.wrench,
            title: days == null
                ? w('No service is set')
                : days < 0
                ? wn(-days, 'Service was due {n} day ago', 'Service was due {n} days ago')
                : days == 0
                ? w('Service is due today')
                : wn(days, 'Next service in {n} day', 'Next service in {n} days'),
            detail: v.serviceKm > 0 ? w('or at {n} km', {'n': m.number(v.serviceKm)}) : null,
            onTap: () => context.push('/garage/edit', extra: v.id),
          ),
        ]),
        YfCard.rows([
          YfRow(
            icon: Ph.broadcast,
            title: w('How far it goes'),
            detail: v.holds > 0
                ? w('{way} with what is left', {'way': m.way(v.holds * v.left / use * 100000)})
                : w('On the map, there and back'),
            onTap: () => context.push('/garage/range', extra: v.id),
          ),
          YfRow(
            icon: v.electric ? Ph.chargingStation : Ph.gasPump,
            title: v.electric ? w('Chargers near you') : w('Fuel prices near you'),
            onTap: () => context.push(v.electric ? '/chargers' : '/fuel'),
          ),
        ]),
        if (fills.isNotEmpty) _Book(v: v, fills: fills),
        YfQuietButton(
          label: w('Change {name}', {'name': v.title}),
          icon: Ph.pencilSimple,
          onPage: true,
          onTap: () => context.push('/garage/edit', extra: v.id),
        ),
        Text(w('New ways are for {name} now.', {'name': v.title}), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }
}

/// How the person went last time, as directions keep it.
const travelLast = Setting('way.travel', '');

/// The fuel book: the use and the cost over time, and the last fills.
class _Book extends ConsumerWidget {
  const _Book({required this.v, required this.fills});
  final MyVehicle v;
  final List<Fill> fills;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), money = ref.watch(moneyProvider);
    final uses = usesOf(fills), unit = fuelUnit(v.fuel);
    final learnt = learn(fills);
    final year = fills.where((f) => f.when > Clock.unix - 365 * 86400).fold(0.0, (s, f) => s + f.money);
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(w('Fuel book'), style: YfType.strong.copyWith(color: p.ink)),
          Text(
            learnt == null
                ? w('After two full fills yfgo knows what it takes.')
                : [
                    w('{n} {unit} for 100 km', {'n': m.number(learnt.$1, 1), 'unit': unit}),
                    if (learnt.$2 > 0) w('{price} for 100 km', {'price': money.say(learnt.$2, m)}),
                    if (year > 0) w('{price} in a year', {'price': money.say(year, m)}),
                  ].join(', '),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          if (uses.length > 1) ...[
            Semantics(
              label: w('Use over time, from {a} to {b} {unit}', {
                'a': m.number(uses.first, 1),
                'b': m.number(uses.last, 1),
                'unit': unit,
              }),
              child: SizedBox(
                height: 64,
                child: CustomPaint(
                  painter: ClimbPainter(uses, line: p.accent, dot: p.surface, least: uses.first * 0.3),
                ),
              ),
            ),
          ],
          for (final f in fills.reversed.take(4))
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      m.day(f.when),
                      '${m.number(f.units, 1)} $unit',
                      if (f.money > 0) money.say(f.money, m),
                      if (f.km > 0) '${m.number(f.km)} km',
                    ].join(', '),
                    style: YfType.caption.copyWith(color: p.inkSoft),
                  ),
                ),
                YfIconButton(
                  icon: Ph.trash,
                  label: w('Remove the fill of {day}', {'day': m.day(f.when)}),
                  iconColor: p.inkSoft,
                  onTap: () => removeFill(ref, f.id),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// All fills of a vehicle, the oldest first.
final fillsProvider = Provider.autoDispose.family<List<Fill>, String>(
  (ref, id) => [
    for (final r in ref.watch(rowsProvider(Table.fills)).value ?? const [])
      if (r['vehicle'] == id) Fill.of(r),
  ]..sort((a, b) => a.when.compareTo(b.when)),
);
