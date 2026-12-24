import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import '../world/ways.dart';
import 'trip.dart';

/// What a taxi of one kind costs by the public tariff.
class TaxiRate {
  const TaxiRate(this.name, this.first, this.firstKm, this.bands);
  final String name;
  final double first, firstKm;

  /// Up to so many km, null for further, and the price of a km.
  final List<(double?, double)> bands;

  double price(double km) {
    var sum = first, from = firstKm;
    for (final (to, per) in bands) {
      if (km <= from) break;
      final end = to == null || km < to ? km : to;
      if (end > from) {
        sum += (end - from) * per;
        from = end;
      }
    }
    return sum;
  }
}

/// The public tariff of a city, from `assets/fares.json`.
class TaxiCity {
  const TaxiCity({
    required this.city,
    required this.at,
    required this.within,
    required this.currency,
    required this.rates,
    required this.since,
    required this.source,
    this.night,
  });
  factory TaxiCity.fromJson(Map j) {
    double n(Object? v) => (v! as num).toDouble();
    final at = j['at'] as List, night = j['night'] as List?;
    return TaxiCity(
      city: j['city'] as String,
      at: (n(at[0]), n(at[1])),
      within: n(j['within']) * 1000,
      currency: j['currency'] as String,
      since: j['since'] as String,
      source: j['source'] as String,
      night: night == null ? null : (night[0] as int, night[1] as int, n(night[2]), n(night[3])),
      rates: [
        for (final r in (j['rates'] as List).cast<Map>())
          TaxiRate(r['name'] as String, n(r['first']), n(r['firstKm']), [
            for (final b in (r['km'] as List).cast<List>()) (b[0] == null ? null : n(b[0]), n(b[1])),
          ]),
      ],
    );
  }

  final String city, currency, since, source;
  final Point at;
  final double within;
  final List<TaxiRate> rates;

  /// From this hour to that one: times, plus.
  final (int, int, double, double)? night;

  bool isNight(int when) {
    final n = night;
    if (n == null) return false;
    final h = moment(when).hour;
    return n.$1 > n.$2 ? h >= n.$1 || h < n.$2 : h >= n.$1 && h < n.$2;
  }

  double price(TaxiRate r, double metres, int when) {
    final p = r.price(metres / 1000);
    return isNight(when) ? p * night!.$3 + night!.$4 : p;
  }
}

final taxiProvider = FutureProvider<List<TaxiCity>>(
  (ref) async => [
    for (final c in (jsonDecode(await rootBundle.loadString('assets/fares.json')) as Map)['taxi'] as List)
      TaxiCity.fromJson(c as Map),
  ],
);

TaxiCity? taxiCityAt(List<TaxiCity> all, Point p) => all.where((c) => metresBetween(c.at, p) < c.within).firstOrNull;

/// "Compared with a taxi": one line in directions, only in cities whose tariff is known.
class TaxiCard extends ConsumerWidget {
  const TaxiCard({super.key, required this.trip, required this.from});
  final TripView trip;
  final Point? from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final car = trip.found[Travel.car]?.ways.firstOrNull, a = from;
    final all = ref.watch(taxiProvider).value;
    final city = car == null || a == null || all == null ? null : taxiCityAt(all, a);
    if (city == null) return const SizedBox.shrink();
    final m = ref.watch(amountsProvider), r = city.rates.first;
    final price = Money(city.currency).say(city.price(r, car!.metres, Clock.unix), m);
    return YfCard(
      child: YfRow(
        icon: Ph.taxi,
        title: w('Compared with a taxi'),
        detail: w('{kind} about {price}', {'kind': w(r.name), 'price': price}),
        onTap: () => context.push('/directions/fare', extra: (car, trip.to.title, a!)),
      ),
    );
  }
}

/// What a taxi or an auto should cost for this way, and whether the driver goes longer than needed.
class FarePage extends ConsumerStatefulWidget {
  const FarePage({super.key, required this.way, required this.to, required this.from});
  final Way way;
  final String to;
  final Point from;
  @override
  ConsumerState<FarePage> createState() => _FarePageState();
}

class _FarePageState extends ConsumerState<FarePage> {
  bool _watching = false;
  double _ridden = 0, _more = 0;
  Point? _last;
  int _asked = 0;
  final _latest = Latest();
  late final MapHands _map = ref.read(mapProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _map
        ..put('route', collection([lineOf(widget.way.line)]))
        ..mark([Pin(widget.way.line.last, icon: 'flag')])
        ..fit(widget.way.line);
    });
  }

  @override
  void dispose() {
    _latest.stop();
    _map.wipe(['route', 'alts', 'pins']);
    super.dispose();
  }

  void _toggle(bool on) {
    setState(() {
      _watching = on;
      _ridden = 0;
      _more = 0;
      _last = on ? ref.read(meProvider).at : null;
    });
    final me = ref.read(meProvider.notifier);
    if (on) {
      me.ask();
      me.need(this, Need.move);
    } else {
      me.done(this);
      _map.put('alts', collection(const []));
    }
  }

  /// What was ridden and what is left by the best way, against the whole way at the start.
  Future<void> _moved(Point at) async {
    final last = _last;
    _last = at;
    if (last != null) _ridden += metresBetween(last, at);
    if (Clock.unix - _asked < 12) return;
    _asked = Clock.unix;
    try {
      final l = await _latest(
        (stop) =>
            ref.read(wayFinderProvider).find(WayAsk(stops: [at, widget.way.line.last], by: YfBy.car, most: 1), stop),
      );
      if (!mounted) return;
      setState(() => _more = (_ridden + l.first.metres - widget.way.metres).clamp(0, double.infinity));
    } on AppFailure {
      // The next position asks again.
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.at), (_, at) {
      if (_watching && at != null) _moved(at);
    });
    final p = context.yf, m = ref.watch(amountsProvider);
    final all = ref.watch(taxiProvider).value;
    final city = all == null ? null : taxiCityAt(all, widget.from);
    final now = Clock.unix;
    return MapPage(
      head: PageTop(w('Fair price for a ride')),
      children: [
        Text(
          w('To {place}, {way}', {'place': widget.to, 'way': m.way(widget.way.metres)}),
          style: YfType.body.copyWith(color: p.inkSoft),
        ),
        if (city == null)
          YfCard(
            child: Text(
              w('The tariff of this city is not in the list yet. Anyone can add it.'),
              style: YfType.body.copyWith(color: p.ink),
            ),
          )
        else ...[
          YfCard.rows([
            for (final r in city.rates)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: YfSize.minTap),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(w(r.name), style: YfType.strong.copyWith(color: p.ink)),
                    ),
                    Text(
                      Money(city.currency).say(city.price(r, widget.way.metres, now), m),
                      style: YfType.title.copyWith(color: p.ink),
                    ),
                  ],
                ),
              ),
          ], gap: 0),
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                YfSwitchRow(
                  icon: Ph.eye,
                  title: w('Watch my ride'),
                  detail: w('Tells you when the driver goes a longer way. Only you see it.'),
                  value: _watching,
                  onChanged: _toggle,
                ),
                if (_watching)
                  Text(
                    _more < 400
                        ? w('{way} ridden. The way is fine so far.', {'way': m.way(_ridden)})
                        : w('{way} longer than needed. That is {price} too much.', {
                            'way': m.way(_more),
                            'price': Money(city.currency).say(
                              city.price(city.rates.first, widget.way.metres + _more, now) -
                                  city.price(city.rates.first, widget.way.metres, now),
                              m,
                            ),
                          }),
                    style: YfType.strong.copyWith(color: _more < 400 ? p.ink : p.warn),
                  ),
              ],
            ),
          ),
          Text(
            [
              w('Public tariff of {city}, from {day}, without luggage and waiting.', {
                'city': city.city,
                'day': city.since,
              }),
              if (city.isNight(now)) w('The night price is counted in.'),
            ].join(' '),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
          YfQuietButton(
            label: w('Where this is from'),
            icon: Ph.link,
            onPage: true,
            onTap: () => launchUrl(Uri.parse(city.source), mode: LaunchMode.externalApplication),
          ),
        ],
      ],
    );
  }
}
