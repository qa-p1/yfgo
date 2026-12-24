import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/api/route.dart';
import 'db/db.dart';
import 'settings.dart';
import 'words/words.dart';

/// A vehicle of the garage. What is 0 is not known, and then nothing is kept off it.
class MyVehicle {
  const MyVehicle({
    this.id = '',
    this.name = '',
    this.kind = YfVehicleKind.car,
    this.fuel = YfFuel.petrol,
    this.height = 0,
    this.width = 0,
    this.length = 0,
    this.weight = 0,
    this.top = 0,
    this.per100 = 0,
    this.holds = 0,
    this.left = 1,
    this.mostKw = 0,
    this.plugs = const [],
    this.service = 0,
    this.serviceKm = 0,
  });

  factory MyVehicle.fromRow(Row r) {
    final j = r.body;
    double n(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return MyVehicle(
      id: r.id,
      name: j['name'] as String? ?? '',
      kind: YfVehicleKind.values.asNameMap()[j['kind']] ?? YfVehicleKind.car,
      fuel: YfFuel.values.asNameMap()[j['fuel']] ?? YfFuel.petrol,
      height: n('height'),
      width: n('width'),
      length: n('length'),
      weight: n('weight'),
      top: n('top'),
      per100: n('per100'),
      holds: n('holds'),
      left: (j['left'] as num?)?.toDouble() ?? 1,
      mostKw: n('mostKw'),
      plugs: [...((j['plugs'] as List?) ?? const []).whereType<String>()],
      service: n('service').toInt(),
      serviceKm: n('serviceKm').toInt(),
    );
  }

  final String id, name;
  final YfVehicleKind kind;
  final YfFuel fuel;

  /// Metres, tonnes with load, km/h.
  final double height, width, length, weight, top;

  /// Litres, kilograms or kWh for 100 km, and how much the tank or the battery holds.
  final double per100, holds;

  /// How full it is, from 0 to 1.
  final double left;

  /// The most that it takes at a charger.
  final double mostKw;
  final List<String> plugs;

  /// The day of the next service, Unix seconds, and the kilometres on the clock then. 0 when not set.
  final int service, serviceKm;

  bool get moto => kind == YfVehicleKind.motorbike;
  bool get electric => fuel == YfFuel.electric;
  YfBy get by => moto ? YfBy.motorbike : YfBy.car;

  /// It has a size that some streets are too small for.
  bool get sized => height > 0 || width > 0 || length > 0 || weight > 0;

  /// What such a vehicle uses, when the person did not say.
  static double usualUse(YfVehicleKind k, YfFuel f) {
    final petrol = switch (k) {
      YfVehicleKind.car => 6.5,
      YfVehicleKind.van => 9.0,
      YfVehicleKind.truck => 28.0,
      YfVehicleKind.bus => 26.0,
      YfVehicleKind.rickshaw => 3.6,
      YfVehicleKind.caravan => 10.5,
      YfVehicleKind.motorbike => 2.4,
    };
    return switch (f) {
      YfFuel.petrol => petrol,
      YfFuel.diesel => petrol * 0.88,
      YfFuel.gas => petrol * 0.72,
      YfFuel.electric => petrol * 2.6,
    };
  }

  /// The use that is counted with, and whether it is only the usual one.
  (double, bool) get use => per100 > 0 ? (per100, false) : (usualUse(kind, fuel), true);

  String get title => name.isEmpty ? kindName(kind) : name;

  YfVehicle get core => YfVehicle(
    kind: kind,
    height: height,
    width: width,
    length: length,
    weight: weight,
    top: top,
    fuel: fuel,
    per100: use.$1,
    holds: holds,
    plugs: plugs,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.name,
    'fuel': fuel.name,
    'height': height,
    'width': width,
    'length': length,
    'weight': weight,
    'top': top,
    'per100': per100,
    'holds': holds,
    'left': left,
    'mostKw': mostKw,
    'plugs': plugs,
    'service': service,
    'serviceKm': serviceKm,
  };

  MyVehicle copy({
    String? name,
    YfVehicleKind? kind,
    YfFuel? fuel,
    double? height,
    double? width,
    double? length,
    double? weight,
    double? top,
    double? per100,
    double? holds,
    double? left,
    double? mostKw,
    List<String>? plugs,
    int? service,
    int? serviceKm,
  }) => MyVehicle(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    fuel: fuel ?? this.fuel,
    height: height ?? this.height,
    width: width ?? this.width,
    length: length ?? this.length,
    weight: weight ?? this.weight,
    top: top ?? this.top,
    per100: per100 ?? this.per100,
    holds: holds ?? this.holds,
    left: left ?? this.left,
    mostKw: mostKw ?? this.mostKw,
    plugs: plugs ?? this.plugs,
    service: service ?? this.service,
    serviceKm: serviceKm ?? this.serviceKm,
  );
}

String kindName(YfVehicleKind k) => switch (k) {
  YfVehicleKind.car => w('Car'),
  YfVehicleKind.van => w('Van'),
  YfVehicleKind.truck => w('Truck'),
  YfVehicleKind.bus => w('Bus'),
  YfVehicleKind.rickshaw => w('Auto rickshaw'),
  YfVehicleKind.caravan => w('Car with caravan'),
  YfVehicleKind.motorbike => w('Motorbike'),
};

String fuelName(YfFuel f) => switch (f) {
  YfFuel.petrol => w('Petrol'),
  YfFuel.diesel => w('Diesel'),
  YfFuel.gas => w('Gas'),
  YfFuel.electric => w('Electric'),
};

/// Litres, kilograms or kilowatt hours.
String fuelUnit(YfFuel f) => switch (f) {
  YfFuel.gas => w('kg'),
  YfFuel.electric => w('kWh'),
  _ => w('l'),
};

/// The ids of the vehicle that is driven now: a car or something larger, and a motorbike.
const carSetting = Setting('garage.car', ''), motoSetting = Setting('garage.moto', '');

/// What a litre, a kilogram and a kWh cost, by the name of the fuel. Set by the person, or from a public list.
const fuelPrices = Setting<Map<String, Object?>>('price.fuel', {});

/// Money for a kilometre on toll roads, and for parking at the end. 0 is not known.
const tollPrice = Setting('price.toll', 0.0), parkingPrice = Setting('price.parking', 0.0);

/// All vehicles, in the order in which they were added.
final garageProvider = Provider<List<MyVehicle>>(
  (ref) => [for (final r in ref.watch(rowsProvider(Table.vehicles)).value ?? const <Row>[]) MyVehicle.fromRow(r)],
);

/// The one that is driven now. Without a garage a usual car or motorbike, of which no size is known.
final vehicleProvider = Provider.family<MyVehicle, YfBy>((ref, by) {
  final moto = by == YfBy.motorbike;
  final all = ref.watch(garageProvider).where((v) => v.moto == moto).toList();
  final id = ref.watch(setting(moto ? motoSetting : carSetting));
  return all.where((v) => v.id == id).firstOrNull ??
      all.firstOrNull ??
      MyVehicle(kind: moto ? YfVehicleKind.motorbike : YfVehicleKind.car);
});

/// The prices for [YfWay.price].
final pricesProvider = Provider.family<YfPrices, YfFuel>((ref, fuel) {
  final p = ref.watch(setting(fuelPrices))[fuel.name];
  final toll = ref.watch(setting(tollPrice)), parking = ref.watch(setting(parkingPrice));
  return YfPrices(
    fuel: p is num && p > 0 ? p.toDouble() : null,
    tollKm: toll > 0 ? toll : null,
    parking: parking > 0 ? parking : null,
  );
});
