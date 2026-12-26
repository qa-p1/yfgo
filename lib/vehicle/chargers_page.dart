import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/keys.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../place/place.dart';
import '../world/chargers.dart';

/// "CCS, Type 2, up to 60 kW, Tata Power", and what is not known is said so.
String chargerWords(Charger c, Amounts m) {
  final missing = [if (c.plugs.isEmpty) w('plug'), if (c.kw == null) w('power'), if (c.price.isEmpty) w('price')];
  return large(
    [
      if (c.works == false) w('does not work now'),
      if (c.plugs.isNotEmpty) c.plugs.map((x) => plugNames[x]!).join(', '),
      if (c.kw != null) w('up to {n} kW', {'n': m.number(c.kw!, c.kw! < 10 ? 1 : 0)}),
      if (c.price.isNotEmpty) c.price,
      if (c.by.isNotEmpty) c.by,
      switch (missing) {
        [] => '',
        [final a] => w('{a} not known', {'a': a}),
        [final a, final b] => w('{a} and {b} not known', {'a': a, 'b': b}),
        _ => w('plug, power and price not known'),
      },
    ].where((x) => x.isNotEmpty).join(', '),
  );
}

/// Chargers near you with plug, power, price and who runs them.
class ChargersPage extends ConsumerStatefulWidget {
  const ChargersPage({super.key});
  @override
  ConsumerState<ChargersPage> createState() => _ChargersPageState();
}

class _ChargersPageState extends ConsumerState<ChargersPage> with OnMap {
  List<Charger>? _all;
  AppFailure? _failure;
  late bool _mine = _plugs.isNotEmpty;
  bool _fast = false;

  List<String> get _plugs {
    final v = ref.read(vehicleProvider(YfBy.car));
    return v.electric ? v.plugs : const [];
  }

  List<Charger> get _list => [
    for (final c in _all ?? const <Charger>[])
      if ((!_mine || c.fits(_plugs)) && (!_fast || (c.kw ?? 0) >= 40)) c,
  ];

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    final at = ref.read(meProvider).at;
    if (at == null) return;
    try {
      // In a large city the known ones first, and then all.
      for (final whole in const [false, true]) {
        final l = await ref.read(chargersProvider).near(at, within: 25000, whole: whole);
        if (!mounted) return;
        if (l.isEmpty && !whole) continue;
        setState(() {
          _all = l;
          _failure = null;
        });
        redraw();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  List<String> get overlays => const ['pins'];

  @override
  void drawOnMap() {
    final l = _list;
    hands.mark([
      for (final (i, c) in l.take(30).indexed)
        Pin(
          c.spot.at,
          icon: 'charging',
          text: c.kw == null ? '' : '${c.kw!.round()} kW',
          id: 'c$i',
          size: 0.8,
          order: 60 - i,
          spot: c.spot,
        ),
    ]);
    if (l.isNotEmpty) hands.fit([?ref.read(meProvider).at, for (final c in l.take(6)) c.spot.at]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), at = ref.watch(meProvider.select((x) => x.at));
    final list = _list, key = ref.watch(setting(chargeMapKey));
    return MapPage(
      head: PageTop(w('Chargers')),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_plugs.isNotEmpty) _chip(w('My plug'), _mine, () => setState(() => _mine = !_mine)),
            _chip(w('Fast ones'), _fast, () => setState(() => _fast = !_fast)),
          ],
        ),
        if (at == null)
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where are you?'),
            detail: w('yfgo needs your place to find what is near you.'),
          )
        else if (_failure case final f?)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
                YfQuietButton(
                  label: f.code == 'key' ? w('Change the key') : w('Try again'),
                  onTap: () => f.code == 'key' ? context.push('/keys').then((_) => _ask()) : _ask(),
                ),
              ],
            ),
          )
        else if (_all == null)
          Text(w('Looking'), style: YfType.body.copyWith(color: p.inkSoft))
        else if (list.isEmpty)
          YfEmpty(
            icon: Ph.chargingStation,
            title: w('None found here'),
            detail: _all!.isEmpty
                ? w('No charger is known within 25 km.')
                : w('There are {n}, but none of them fits what you chose.', {'n': _all!.length}),
          )
        else
          YfCard.rows([
            for (final c in list.take(30))
              YfRow(
                icon: Ph.chargingStation,
                title: c.spot.name.isEmpty ? w('Charger') : c.spot.name,
                detail: chargerWords(c, m),
                trailing: Text(m.way(metresBetween(at, c.spot.at)), style: YfType.caption.copyWith(color: p.inkSoft)),
                onTap: () => Place.open(context, c.spot),
              ),
          ]),
        if (key.isEmpty)
          YfCard(
            child: YfRow(
              icon: Ph.key,
              title: w('Know more chargers'),
              detail: w('Open Charge Map has prices and what works. It wants a free key of your own.'),
              onTap: () => context.push('/keys').then((_) => _ask()),
            ),
          )
        else
          Text(w('Also from {name}.', {'name': Chargers.chargeMap}), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }

  Widget _chip(String text, bool on, VoidCallback onTap) {
    final p = context.yf;
    return YfPress(
      radius: YfRadii.chip,
      color: on ? p.accent : p.surface,
      selected: on,
      onTap: () {
        onTap();
        redraw();
      },
      child: SizedBox(
        height: YfSize.minTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            widthFactor: 1,
            child: Text(text, style: YfType.strong.copyWith(color: on ? p.onAccent : p.ink)),
          ),
        ),
      ),
    );
  }
}
