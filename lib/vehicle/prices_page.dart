import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/garage.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/number_row.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import 'fuel.dart';

/// What a litre, toll roads and parking cost, for the price of each way.
class PricesPage extends ConsumerWidget {
  const PricesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.read(settingsProvider.notifier), p = context.yf;
    final prices = ref.watch(setting(fuelPrices)), sign = ref.watch(moneyProvider).sign;
    final mine = {for (final v in ref.watch(garageProvider)) v.fuel};
    final fuels = mine.isEmpty ? {YfFuel.petrol, YfFuel.diesel} : mine;
    return MapPage(
      head: PageTop(w('Prices')),
      children: [
        YfCard(
          child: Column(
            children: [
              for (final f in fuels)
                NumberRow(
                  label: '${fuelName(f)}, ${fuelUnit(f)}',
                  value: (prices[f.name] as num?)?.toDouble() ?? 0,
                  unit: sign,
                  onChanged: (x) => s.put(fuelPrices, {
                    for (final e in s.get(fuelPrices).entries)
                      if (e.key != f.name) e.key: e.value,
                    if (x > 0) f.name: x,
                  }),
                ),
              NumberRow(
                label: w('Toll for 1 km'),
                value: ref.watch(setting(tollPrice)),
                unit: sign,
                onChanged: (x) => s.put(tollPrice, x),
              ),
              NumberRow(
                label: w('Parking at the end'),
                value: ref.watch(setting(parkingPrice)),
                unit: sign,
                onChanged: (x) => s.put(parkingPrice, x),
              ),
            ],
          ),
        ),
        Text(
          w('What is empty is not counted, and each way says what is missing in its price.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        if (hasFuelList(ref.watch(setting(countrySetting))))
          YfCard(
            child: YfRow(
              icon: Ph.gasPump,
              title: w('Fuel prices near you'),
              detail: w('From the public list of this country'),
              onTap: () => context.push('/fuel'),
            ),
          ),
      ],
    );
  }
}
