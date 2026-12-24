import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/db/db.dart';
import '../core/garage.dart';
import '../core/rust.dart';
import '../core/settings.dart';

/// One fill of the fuel book.
class Fill {
  const Fill({
    this.id = '',
    required this.when,
    required this.km,
    required this.units,
    required this.money,
    this.full = true,
  });
  factory Fill.of(Row r) => Fill(
    id: r.id,
    when: (r['when'] as num? ?? 0).toInt(),
    km: (r['km'] as num? ?? 0).toDouble(),
    units: (r['units'] as num? ?? 0).toDouble(),
    money: (r['money'] as num? ?? 0).toDouble(),
    full: r['full'] != false,
  );
  final String id;
  final int when;

  /// Kilometres on the clock. 0 when the person did not say.
  final double km;
  final double units, money;
  final bool full;
}

/// Units and money for 100 km out of the book, null until there are two full fills with kilometres.
(double, double)? learn(List<Fill> l) {
  try {
    final r = learntUse(
      fills: [
        for (final f in l)
          if (f.km > 0) YfFill(km: f.km, units: f.units, money: f.money, full: f.full),
      ],
    );
    return r.$1.isFinite && r.$1 > 0 ? r : null;
  } on YfError {
    return null;
  }
}

/// The use between each full fill and the full one before, for the picture.
List<double> usesOf(List<Fill> l) {
  final out = <double>[];
  double? from;
  var units = 0.0;
  for (final f in l) {
    if (from != null) units += f.units;
    if (!f.full || f.km <= 0) continue;
    if (from != null && f.km > from) out.add(units / (f.km - from) * 100);
    from = f.km;
    units = 0;
  }
  return out;
}

/// Writes a fill down. The vehicle is as full as was said, its use is learnt, and the price of a litre is known for all ways.
Future<void> addFill(WidgetRef ref, MyVehicle v, Fill f, List<Fill> before) async {
  final db = ref.read(dbProvider), s = ref.read(settingsProvider.notifier);
  await db.put(Table.fills, {
    'vehicle': v.id,
    'when': f.when,
    'km': f.km,
    'units': f.units,
    'money': f.money,
    'full': f.full,
  });
  if (f.money > 0 && f.units > 0) {
    s.put(fuelPrices, {...s.get(fuelPrices), v.fuel.name: f.money / f.units});
  }
  final learnt = learn([...before, f]);
  await db.put(
    Table.vehicles,
    v
        .copy(
          per100: learnt?.$1,
          left: f.full ? 1 : (v.holds > 0 ? (v.left + f.units / v.holds).clamp(0, 1).toDouble() : v.left),
        )
        .toJson(),
    id: v.id,
  );
}

Future<void> removeFill(WidgetRef ref, String id) => ref.read(dbProvider).remove(Table.fills, id);
