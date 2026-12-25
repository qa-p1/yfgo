import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../place/place.dart';
import 'fuel.dart';

/// Metres from a point to a line.
double fromLine(List<Point> l, Point p) {
  var best = double.infinity;
  for (var i = 1; i < l.length; i++) {
    final a = l[i - 1], b = l[i], k = math.cos(p.$2 * math.pi / 180);
    final dx = (b.$1 - a.$1) * k, dy = b.$2 - a.$2, d = dx * dx + dy * dy;
    final t = d == 0 ? 0.0 : (((p.$1 - a.$1) * k * dx + (p.$2 - a.$2) * dy) / d).clamp(0.0, 1.0);
    best = math.min(best, metresBetween(p, (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t)));
  }
  return best;
}

/// The cheapest fuel near you, or near a way, where the country publishes prices.
class FuelPage extends ConsumerStatefulWidget {
  const FuelPage({super.key, this.line});

  /// The way that is left. The chosen station comes back and becomes a stop.
  final List<Point>? line;
  @override
  ConsumerState<FuelPage> createState() => _FuelPageState();
}

class _FuelPageState extends ConsumerState<FuelPage> with OnMap {
  late YfFuel _fuel = ref.read(vehicleProvider(YfBy.car)).fuel == YfFuel.electric
      ? YfFuel.petrol
      : ref.read(vehicleProvider(YfBy.car)).fuel;
  List<FuelStop>? _all;
  AppFailure? _failure;

  Point? get _from => widget.line?.first ?? ref.read(meProvider).at;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    final from = _from;
    if (from == null) return;
    setState(() => _failure = null);
    try {
      final line = widget.line;
      final at = line == null ? [from] : _points(line);
      final country = ref.read(settingsProvider.notifier).get(countrySetting);
      var l = await ref.read(fuelFinder).around(country, at, within: line == null ? 10000 : 6000);
      if (line != null) l = l.where((s) => fromLine(line, s.spot.at) < 2500).toList();
      if (mounted) setState(() => _all = l);
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted) setState(() => _failure = e);
    }
  }

  /// A point each 9 km, ten at most: more would ask too often.
  static List<Point> _points(List<Point> l) {
    var gone = 0.0, whole = 0.0;
    for (var i = 1; i < l.length; i++) {
      whole += metresBetween(l[i - 1], l[i]);
    }
    final step = math.max(9000.0, whole / 9);
    final out = [l.first];
    for (var i = 1; i < l.length; i++) {
      gone += metresBetween(l[i - 1], l[i]);
      if (gone >= step) {
        out.add(l[i]);
        gone = 0;
      }
    }
    return out;
  }

  List<FuelStop> get _list => [
    for (final s in _all ?? const <FuelStop>[])
      if (s.prices[_fuel] != null) s,
  ]..sort((a, b) => a.prices[_fuel]!.compareTo(b.prices[_fuel]!));

  @override
  List<String> get overlays => const ['pins', 'route'];

  @override
  void drawOnMap() {
    final l = _list.take(20).toList();
    if (widget.line case final line?) hands.put('route', collection([lineOf(line)]));
    hands.mark([
      for (final (i, s) in l.indexed)
        Pin(s.spot.at, icon: 'fuel', text: s.prices[_fuel]!.toStringAsFixed(3), id: 'f$i', order: 50 - i, spot: s.spot),
    ]);
    if (l.isNotEmpty) hands.fit([?_from, for (final s in l.take(8)) s.spot.at]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), from = _from, list = _list;
    final country = ref.watch(setting(countrySetting));
    const euro = Money('EUR');
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          PageTop(widget.line == null ? w('Fuel prices near you') : w('Cheapest fuel on the way')),
          YfChips<YfFuel>(
            value: _fuel,
            choices: [
              for (final f in const [YfFuel.petrol, YfFuel.diesel, YfFuel.gas]) YfChoice(f, fuelName(f)),
            ],
            onChanged: (f) {
              setState(() => _fuel = f);
              redraw();
            },
          ),
        ],
      ),
      children: [
        if (from == null)
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where are you?'),
            detail: w('yfgo needs your place to look for prices near you.'),
          )
        else if (_failure case final f?)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
                switch (f.code) {
                  'key' => YfQuietButton(
                    label: w('Add a key'),
                    icon: Ph.key,
                    onTap: () => context.push('/keys').then((_) => _ask()),
                  ),
                  'no-list' => YfQuietButton(
                    label: w('Set your own price'),
                    icon: Ph.pencilSimple,
                    onTap: () => context.push('/garage/prices'),
                  ),
                  _ => YfQuietButton(label: w('Try again'), icon: Ph.arrowClockwise, onTap: _ask),
                },
              ],
            ),
          )
        else if (_all == null)
          Text(w('Asking for the prices'), style: YfType.body.copyWith(color: p.inkSoft))
        else if (list.isEmpty)
          Text(w('No station with this fuel is on the list here.'), style: YfType.body.copyWith(color: p.inkSoft))
        else ...[
          YfCard.rows([
            for (final s in list.take(20))
              YfRow(
                icon: Ph.gasPump,
                title: s.spot.name.isEmpty ? s.spot.street : s.spot.name,
                detail: [
                  m.way(widget.line == null ? metresBetween(from, s.spot.at) : fromLine(widget.line!, s.spot.at)),
                  if (s.open == false) w('closed now'),
                  if (s.spot.name.isNotEmpty && s.spot.street.isNotEmpty) s.spot.street,
                ].join(', '),
                trailing: Text(
                  '${euro.sign}${m.number(s.prices[_fuel]!, 3)}',
                  style: YfType.number.copyWith(color: p.ink),
                ),
                onTap: () => widget.line == null ? Place.open(context, s.spot) : leave(context, s.spot),
              ),
          ]),
          Text(
            w('From {name}. Prices for one {unit}.', {'name': fuelLists[country] ?? '', 'unit': fuelUnit(_fuel)}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }
}
