import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/hours.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/settings.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/weather.dart';
import '../core/words/amounts.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/layers/layer.dart';
import '../map/looks/inks.dart';
import '../map/looks/kind_colours.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import 'keyed.dart';

/// The colour of the air by its index.
Color airColour(double index) => colourOf(Inks.air[(index / 20).floor().clamp(0, Inks.air.length - 1)]);

/// What changes soon: "Rain at 17:00", "Dry from 18:00".
String? rainSays(Forecast f, Amounts a, int zone) => switch (f.turnOfRain()) {
  (final t, true) => w('Rain from {t}', {'t': a.hour(t, zone: zone)}),
  (final t, false) => w('Dry from {t}', {'t': a.hour(t, zone: zone)}),
  null => (f.now?.wet ?? false) ? w('Rain for the next hours') : null,
};

/// The weather of any point: now, today hour by hour, and ten days.
class WeatherPage extends ConsumerWidget {
  const WeatherPage({super.key, this.spot});
  final Spot? spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = ref.watch(amountsProvider);
    final at = spot?.at ?? ref.watch(meProvider.select((m) => m.at)) ?? ref.read(mapProvider).middle;
    final asked = ref.watch(weatherProvider(weatherAt(at))), f = asked.value, now = f?.now;
    final z = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix).offset;
    final date = yfDateAt(lon: at.$1, lat: at.$2, when: Clock.unix);
    final sun = yfSunDay(lon: at.$1, lat: at.$2, date: date);
    final night = yfSun(lon: at.$1, lat: at.$2, when: Clock.unix).height < 0;
    final (words, sign) = skySays(now?.code, night: night);
    final soon = f == null ? null : rainSays(f, a, z);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(spot == null || spot!.title.isEmpty ? w('Weather') : spot!.title),
          if (now?.heat case final h?)
            Row(
              spacing: 14,
              children: [
                Icon(sign, size: 46, color: p.ink),
                Text(a.heat(h), style: YfType.headline.copyWith(color: p.ink, fontSize: 46, height: 1.1)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(words, style: YfType.strong.copyWith(color: p.ink)),
                      Text(
                        [
                          if (now!.feels case final x? when (x - h).abs() >= 1.5) w('feels like {t}', {'t': a.heat(x)}),
                          ?soon,
                        ].join(', '),
                        style: YfType.body.copyWith(color: p.inkSoft),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      children: [
        if (f == null)
          asked.hasError
              ? CalmCard(
                  AppFailure.of(asked.error!).say,
                  icon: Ph.cloudSlash,
                  action: w('Try again'),
                  onAction: () => ref.invalidate(weatherProvider(weatherAt(at))),
                )
              : const RowsComing(rows: 4)
        else ...[
          _Hours(f, a, z),
          _Days(f.days(z), a, z),
          if (now != null)
            YfCard.rows([
              if (now.air case final x?)
                YfRow(
                  icon: Ph.wind,
                  title: w('The air is {how}', {'how': airSays(x)}),
                  detail: w('Index {n}. Up to 20 is good, over 80 is bad.', {'n': x.round()}),
                  trailing: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(color: airColour(x), shape: BoxShape.circle),
                  ),
                ),
              if (ref.watch(stationProvider(at)).value case final s?)
                YfRow(
                  icon: Ph.gauge,
                  title: w('{n} measured at {place}', {'n': s.index, 'place': s.name}),
                  detail: w('Index of the USA, {way} away. By {who}', {
                    'way': a.way(metresBetween(at, s.at)),
                    'who': s.by.join(', '),
                  }),
                  onTap: s.page.isEmpty ? null : () => openOut(context, s.page),
                ),
              if (now.wind case final x?)
                YfRow(
                  icon: Ph.flag,
                  title: w('Wind {n}, from the {wind}', {
                    'n': '${a.speed(x)} ${a.speedWord}',
                    'wind': wind(now.windFrom ?? 0),
                  }),
                  detail: (now.gust ?? 0) > x * 1.4
                      ? w('Gusts up to {n}', {'n': '${a.speed(now.gust!)} ${a.speedWord}'})
                      : null,
                  trailing: const SizedBox.shrink(),
                ),
              if (now.uv case final x? when x >= 1)
                YfRow(
                  icon: Ph.sun,
                  title: w('UV {n}', {'n': x.round()}),
                  detail: x >= 8
                      ? w('Very strong. Stay in the shade at noon.')
                      : x >= 3
                      ? w('Strong enough to burn. Cover your skin.')
                      : w('Harmless'),
                  trailing: const SizedBox.shrink(),
                ),
              if (sun.rise != null && sun.set_ != null)
                YfRow(
                  icon: Ph.sunHorizon,
                  title: w('Sun from {a} to {b}', {'a': a.hour(sun.rise!, zone: z), 'b': a.hour(sun.set_!, zone: z)}),
                  detail: w('Where the light falls, hour by hour'),
                  onTap: () => context.push('/sun'),
                ),
            ]),
          YfCard.rows([
            _layer(ref, 'rain', Ph.cloudRain, w('Rain on the map'), w('The last two hours and the next')),
            _layer(ref, 'air', Ph.wind, w('Air on the map'), w('Where it is good and where it is bad')),
          ]),
          Text(
            w('By {who}, asked {t} ago.', {'who': f.from, 't': a.time(math.max(60, Clock.unix - f.asked).toDouble())}),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }

  Widget _layer(WidgetRef ref, String id, IconData icon, String title, String detail) {
    final on = ref.watch(setting(layersOn)).contains(id);
    final layer = MapLayers.all.value.where((l) => l.id == id).firstOrNull;
    return YfSwitchRow(
      icon: icon,
      title: title,
      detail: detail,
      value: on,
      onChanged: (x) => layer == null ? null : ref.read(layersProvider.notifier).put(layer, x),
    );
  }
}

/// The next 24 hours side by side.
class _Hours extends StatelessWidget {
  const _Hours(this.f, this.a, this.zone);
  final Forecast f;
  final Amounts a;
  final int zone;

  @override
  Widget build(BuildContext context) {
    final p = context.yf, now = Clock.unix;
    final l = [
      for (final h in f.hours)
        if (h.when > now - 3600 && h.when < now + 25 * 3600) h,
    ];
    return YfCard(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: SizedBox(
        height: 104 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.7),
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          itemCount: l.length,
          itemBuilder: (context, i) {
            final h = l[i], chance = h.chance ?? (h.wet ? 100 : 0);
            final (says, sign) = skySays(h.code, night: _dark(h.when));
            return Semantics(
              label: '${a.hour(h.when, zone: zone)}, ${h.heat == null ? '' : a.heat(h.heat!)}, $says',
              excludeSemantics: true,
              child: SizedBox(
                width: 58 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      i == 0 ? w('Now') : a.hour(h.when, zone: zone),
                      maxLines: 1,
                      style: YfType.small.copyWith(color: p.inkSoft),
                    ),
                    Icon(sign, size: 22, color: p.ink),
                    Text(chance >= 20 ? '${chance.round()}%' : ' ', style: YfType.small.copyWith(color: p.accentText)),
                    Text(h.heat == null ? '' : a.heat(h.heat!), style: YfType.strong.copyWith(color: p.ink)),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  bool _dark(int when) {
    final h = ((when + zone) ~/ 3600) % 24;
    return h < 6 || h >= 19;
  }
}

/// Day after day, each with a bar from its lowest to its highest heat.
class _Days extends StatelessWidget {
  const _Days(this.all, this.a, this.zone);
  final List<WeatherDay> all;
  final Amounts a;
  final int zone;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    final l = [
      for (final d in all)
        if (d.high != null) d,
    ];
    if (l.isEmpty) return const SizedBox.shrink();
    final low = l.map((d) => d.low!).reduce(math.min), high = l.map((d) => d.high!).reduce(math.max);
    return YfCard(
      child: Column(
        spacing: 14,
        children: [
          for (final (i, d) in l.indexed)
            Row(
              spacing: 10,
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    i == 0 ? w('Today') : a.day(d.begins + 43200, zone: zone),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: YfType.strong.copyWith(color: p.ink, fontSize: 14),
                  ),
                ),
                Icon(skySays(d.code).$2, size: 20, color: p.ink, semanticLabel: skySays(d.code).$1),
                SizedBox(
                  width: 38 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.6),
                  child: Text(
                    d.chance >= 20 ? '${d.chance.round()}%' : '',
                    style: YfType.small.copyWith(color: p.accentText),
                  ),
                ),
                Text(a.heat(d.low!), style: YfType.small.copyWith(color: p.inkSoft)),
                Expanded(
                  flex: 3,
                  child: SizedBox(
                    height: 6,
                    child: CustomPaint(
                      painter: _Span(
                        (d.low! - low) / math.max(1, high - low),
                        (d.high! - low) / math.max(1, high - low),
                        p.raised,
                        p.accent,
                      ),
                    ),
                  ),
                ),
                Text(a.heat(d.high!), style: YfType.strong.copyWith(color: p.ink, fontSize: 14)),
              ],
            ),
        ],
      ),
    );
  }
}

class _Span extends CustomPainter {
  const _Span(this.from, this.to, this.ground, this.ink);
  final double from, to;
  final Color ground, ink;
  @override
  void paint(Canvas canvas, Size s) {
    RRect bar(double a, double b) => RRect.fromLTRBR(
      s.width * a,
      0,
      math.max(s.width * b, s.width * a + s.height),
      s.height,
      Radius.circular(s.height / 2),
    );
    canvas
      ..drawRRect(bar(0, 1), Paint()..color = ground)
      ..drawRRect(bar(from, to), Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_Span o) => o.from != from || o.to != to || o.ink != ink || o.ground != ground;
}

/// The weather on the start page may be switched off.
const badgeSetting = Setting('map.weather', true);

/// The weather of the place that the map shows, small in the upper corner. It opens the page.
class WeatherBadge extends ConsumerWidget {
  const WeatherBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(setting(badgeSetting)) || ref.watch(setting(onlyOffline))) return const SizedBox.shrink();
    final hands = ref.watch(mapProvider);
    return ValueListenableBuilder(
      valueListenable: hands.resting,
      builder: (context, cam, _) {
        // From far away a single number for the whole country would be nonsense.
        return cam == null || cam.zoom < 8 ? const SizedBox.shrink() : _Badge(cam.at);
      },
    );
  }
}

class _Badge extends ConsumerWidget {
  const _Badge(this.at);
  final Point at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(weatherProvider(weatherAt(at))).value, now = f?.now;
    if (now?.heat == null) return const SizedBox.shrink();
    final p = context.yf, a = ref.watch(amountsProvider);
    final night = yfSun(lon: at.$1, lat: at.$2, when: Clock.unix).height < 0;
    final (says, sign) = skySays(now!.code, night: night);
    return YfPress(
      onTap: () => context.push(
        '/weather',
        extra: Spot(at: at, source: 'you'),
      ),
      radius: 15,
      color: p.surface,
      label: [
        w('Weather'),
        a.heat(now.heat!),
        says,
        if (now.air case final x?) w('The air is {how}', {'how': airSays(x)}),
      ].join(', '),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Icon(sign, size: 18, color: p.ink),
              Text(a.heat(now.heat!), style: YfType.strong.copyWith(color: p.ink, fontSize: 14)),
              if (now.air case final x?)
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(color: airColour(x), shape: BoxShape.circle),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Puts the badge where nothing else is: the upper left corner.
class WeatherOnMap extends StatelessWidget {
  const WeatherOnMap({super.key});
  @override
  Widget build(BuildContext context) =>
      PositionedDirectional(top: MediaQuery.paddingOf(context).top + 12, start: 12, child: const WeatherBadge());
}
