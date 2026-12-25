import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/leave.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/chargers.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'range_page.dart';

/// It never goes under this on the way, and so much is left at the target.
const lowestCharge = Setting('charge.lowest', 0.1), arriveCharge = Setting('charge.arrive', 0.2);

/// A long trip of an electric car: short stops at the best chargers. Gives back the stops when they are taken.
class ChargePage extends ConsumerStatefulWidget {
  const ChargePage({super.key, required this.ask, required this.to});
  final WayAsk ask;
  final Spot to;
  @override
  ConsumerState<ChargePage> createState() => _ChargePageState();
}

class _ChargePageState extends ConsumerState<ChargePage> with OnMap {
  final _latest = Latest();
  List<Charger> _chargers = const [];
  YfCharged? _plan;
  Way? _way;
  AppFailure? _failure;
  double? _heat;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _ask() : null);
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  Future<void> _ask() async {
    final v = ref.read(vehicleProvider(YfBy.car)), s = ref.read(settingsProvider.notifier);
    setState(() {
      _plan = null;
      _failure = null;
    });
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      if (!mounted) return;
      if (roads == null || ref.read(regionsProvider).isEmpty) {
        throw AppFailure('no-streets', w('Save the regions on the way first. The stops are planned on their streets.'));
      }
      final finder = ref.read(wayFinderProvider), known = ref.read(chargersProvider);
      _heat ??= await heatAt(ref, widget.ask.stops.first);
      if (_chargers.isEmpty) {
        final direct = await _latest((stop) => finder.find(widget.ask, stop));
        _chargers = [
          for (final c in await known.along(direct.first.line))
            if (c.works != false && c.fits(v.plugs)) c,
        ];
      }
      if (_chargers.isEmpty) throw AppFailure('none', w('No charger for your plug is known on this way.'));
      final trip = await finder.trip(widget.ask);
      final plan = await _latest(
        (stop) => roads.charged(
          trip: trip,
          chargers: [for (final c in _chargers) c.core],
          how: YfCharging(
            start: v.left,
            lowest: s.get(lowestCharge),
            arrive: s.get(arriveCharge),
            mostKw: v.mostKw > 0 ? v.mostKw : 50,
            weather: YfWeather(celsius: _heat ?? 20, wind: 0),
          ),
          stop: stop,
        ),
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _way = Way(plan.way);
      });
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!mounted || e.stopped) return;
      setState(
        () => _failure = e.code == 'nothing'
            ? AppFailure('nothing', w('With the chargers that are known here the charge does not last.'))
            : e,
      );
    }
  }

  @override
  List<String> get overlays => const ['route', 'pins'];

  @override
  void drawOnMap() {
    final way = _way, plan = _plan;
    if (way == null || plan == null) return;
    hands
      ..put('route', collection([lineOf(way.line)]))
      ..mark([
        Pin(way.line.last, icon: 'flag', order: 90),
        for (final (i, s) in plan.stops.indexed)
          Pin(
            _chargers[s.charger].spot.at,
            icon: 'charging',
            id: 's$i',
            order: 80 - i,
            spot: _chargers[s.charger].spot,
          ),
      ])
      ..fit(way.line);
  }

  int _percent(double x) => (x * 100).round();

  @override
  Widget build(BuildContext context) {
    final p = context.yf, m = ref.watch(amountsProvider), money = ref.watch(moneyProvider);
    final plan = _plan, v = ref.watch(vehicleProvider(YfBy.car)), s = ref.read(settingsProvider.notifier);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('Stops to charge')),
          if (plan != null)
            Text(
              plan.stops.isEmpty
                  ? w('No stop is needed')
                  : wn(plan.stops.length, '{n} stop, {time} in all', '{n} stops, {time} in all', {
                      'time': m.time(plan.seconds),
                    }),
              style: YfType.heading.copyWith(color: p.ink),
            ),
        ],
      ),
      bottom: plan == null
          ? null
          : YfPrimaryButton(
              label: w('Take this trip'),
              icon: Ph.check,
              trailing: w('there at {time}', {'time': m.hour(Clock.unix + plan.seconds.round())}),
              onTap: () => leave(context, <Spot>[for (final x in plan.stops) _chargers[x.charger].spot]),
            ),
      children: [
        if (_failure case final f?)
          YfCard(
            child: Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
          )
        else if (plan == null)
          Text(w('Looking for the best stops'), style: YfType.body.copyWith(color: p.inkSoft))
        else
          YfCard.rows([
            YfRow(
              icon: Ph.batteryFull,
              title: w('Set off with {n}%', {'n': _percent(v.left)}),
              detail: '${v.title}, ${_heat == null ? w('a mild day') : w('{heat} outside', {'heat': m.heat(_heat!)})}',
            ),
            for (final x in plan.stops)
              YfRow(
                icon: Ph.chargingStation,
                title: _chargers[x.charger].spot.name.isEmpty ? w('Charger') : _chargers[x.charger].spot.name,
                detail: [
                  w('after {way}', {'way': m.way(x.metres)}),
                  w('from {a}% to {b}% in {time}', {
                    'a': _percent(x.come),
                    'b': _percent(x.leave),
                    'time': m.time(x.seconds),
                  }),
                  if (x.price != null) money.say(x.price!, m) else w('price not known'),
                  if (_chargers[x.charger].kw == null) w('power not known'),
                ].join(', '),
              ),
            YfRow(
              icon: Ph.flagCheckered,
              title: w('Arrive with {n}%', {'n': _percent(plan.arrive)}),
              detail: widget.to.title,
            ),
          ]),
        YfCard(
          child: Column(
            children: [
              YfSliderRow(
                label: w('Never under'),
                value: ref.watch(setting(lowestCharge)) * 100,
                min: 5,
                max: 40,
                onChanged: (x) => s.put(lowestCharge, (x / 100 * 20).round() / 20),
                onChangeEnd: (_) => _ask(),
              ),
              YfSliderRow(
                label: w('Left at the end'),
                value: ref.watch(setting(arriveCharge)) * 100,
                min: 5,
                max: 80,
                onChanged: (x) => s.put(arriveCharge, (x / 100 * 20).round() / 20),
                onChangeEnd: (_) => _ask(),
              ),
            ],
          ),
        ),
        if (v.plugs.isEmpty)
          Text(
            w('Say which plug your car has, and only chargers that fit are taken.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}
