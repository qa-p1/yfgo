import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/looks/inks.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../world/buildings.dart';

/// Days since 1970 of the first [month] and [day] that comes.
int nextDay(int today, int month, int day) {
  final t = DateTime.fromMillisecondsSinceEpoch(today * 86400000, isUtc: true);
  final d = DateTime.utc(t.year, month, day).millisecondsSinceEpoch ~/ 86400000;
  return d >= today ? d : DateTime.utc(t.year + 1, month, day).millisecondsSinceEpoch ~/ 86400000;
}

/// Where the shade falls at any hour of any day, and what sun and moon do.
class SunPage extends ConsumerStatefulWidget {
  const SunPage({super.key});
  @override
  ConsumerState<SunPage> createState() => _SunPageState();
}

class _SunPageState extends ConsumerState<SunPage> {
  /// From here on the houses are worth their shade.
  static const near = 14.6;

  late final MapHands map = ref.read(mapProvider);
  late final ShownHour _hour = ref.read(hourProvider.notifier);
  late Point _at = map.middle;
  late YfZone _zone = yfZone(lon: _at.$1, lat: _at.$2, when: Clock.unix);
  late final int _today = (Clock.unix + _zone.offset) ~/ 86400;
  late int _day = _today;
  late int _minute = (Clock.unix + _zone.offset) % 86400 ~/ 60;
  Timer? _rest;
  YfBuildings? _houses;
  bool _loading = false, _none = false;
  int _run = 0;
  bool _drawing = false, _again = false;

  int get _when => _day * 86400 + _minute * 60 - _zone.offset;

  @override
  void initState() {
    super.initState();
    _hour;
    map.cam.addListener(_moved);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = map.cam.value;
      if (c != null && ref.read(settingsProvider.notifier).get(threeSetting) && c.zoom >= near) map.fly(_at, pitch: 48);
      _load();
      _lines();
    });
  }

  @override
  void dispose() {
    map.cam.removeListener(_moved);
    _rest?.cancel();
    map.wipe(['shade', 'lines']);
    Future.microtask(() => _hour.put(null));
    super.dispose();
  }

  void _moved() {
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() {
        _at = map.middle;
        _zone = yfZone(lon: _at.$1, lat: _at.$2, when: Clock.unix);
      });
      _load();
      _lines();
    });
  }

  bool get _close => (map.cam.value?.zoom ?? 0) >= near;

  Future<void> _load() async {
    final run = ++_run;
    if (!_close) {
      _houses = null;
      map.wipe(['shade']);
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = _houses == null);
    final b = await buildingsIn(map.seen);
    if (!mounted || run != _run) return;
    setState(() {
      _houses = b;
      _loading = false;
      _none = (b?.count() ?? 0) == 0;
    });
    await _shade();
  }

  /// One after the other: while the finger slides only the newest hour is drawn.
  Future<void> _shade() async {
    if (_drawing) {
      _again = true;
      return;
    }
    _drawing = true;
    do {
      _again = false;
      final b = _houses, sun = yfSun(lon: _at.$1, lat: _at.$2, when: _when);
      if (b == null || sun.height <= 0) {
        map.wipe(['shade']);
        continue;
      }
      final json = await b.shadeJson(sun: sun);
      if (mounted) map.put('shade', (jsonDecode(json) as Map).cast());
    } while (_again && mounted);
    _drawing = false;
  }

  /// Lines on the ground to where the sun comes up, where it goes down, and where it stands now.
  void _lines() {
    final d = yfSunDay(lon: _at.$1, lat: _at.$2, date: _day), sun = yfSun(lon: _at.$1, lat: _at.$2, when: _when);
    _hour.put(sun.height > -0.833);
    List<Point> to(double degrees) => yfLineTo(lon: _at.$1, lat: _at.$2, azimuth: degrees, metres: 60000);
    map.put(
      'lines',
      collection([
        if (d.riseAt != null) lineOf(to(d.riseAt!), {'c': Inks.rise, 'w': 4}),
        if (d.setAt != null) lineOf(to(d.setAt!), {'c': Inks.set_, 'w': 4}),
        if (sun.height > 0) lineOf(to(sun.azimuth), {'c': Inks.sun, 'w': 3, 'dash': 1}),
      ]),
    );
  }

  void _put({int? minute, int? day}) {
    setState(() {
      _minute = minute ?? _minute;
      _day = day ?? _day;
    });
    _shade();
    _lines();
  }

  Future<void> _pick() async {
    final now = DateTime.fromMillisecondsSinceEpoch(_day * 86400000, isUtc: true);
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
    );
    if (d != null && mounted) _put(day: DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider.select((m) => m.at));
    final sun = yfSun(lon: _at.$1, lat: _at.$2, when: _when), day = yfSunDay(lon: _at.$1, lat: _at.$2, date: _day);
    final moon = yfMoon(lon: _at.$1, lat: _at.$2, when: _when);
    final (moonUp, moonDown) = yfMoonDay(lon: _at.$1, lat: _at.$2, date: _day);
    String hour(int t) => a.hour(t, zone: _zone.offset);
    String span(YfGlow g) => w('{from} to {to}', {'from': hour(g.from), 'to': hour(g.to)});
    final south = _at.$2 < 0, june = nextDay(_today, 6, 21), december = nextDay(_today, 12, 21);
    final days = {
      _today: w('Today'),
      nextDay(_today, 3, 20): w('March'),
      if (south) december: w('December') else june: w('June'),
      if (south) june: w('Shortest day') else december: w('Shortest day'),
    };
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          PageTop(w('Sun and shade')),
          Semantics(
            liveRegion: true,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(hour(_when), style: YfType.display.copyWith(color: p.ink)),
                Text(
                  sun.height > 0
                      ? w('{n}° high, from {where}', {'n': sun.height.round(), 'where': wind(sun.azimuth)})
                      : w('The sun is down'),
                  style: YfType.body.copyWith(color: p.inkSoft),
                ),
              ],
            ),
          ),
        ],
      ),
      children: [
        Slider(
          value: math.min(_minute, 1435).toDouble(),
          max: 1435,
          divisions: 287,
          semanticFormatterCallback: (v) => hour(_day * 86400 + v.round() * 60 - _zone.offset),
          onChanged: (v) => _put(minute: v.round()),
        ),
        YfChips<int>(
          choices: [
            for (final MapEntry(:key, :value) in days.entries) YfChoice(key, value),
            YfChoice(-1, days.containsKey(_day) ? w('Another day') : a.day(_day * 86400, zone: 0)),
          ],
          value: days.containsKey(_day) ? _day : -1,
          onChanged: (d) => d == -1 ? _pick() : _put(day: d),
        ),
        if (!_close)
          CalmCard(
            w('Come closer to see where the shade of the houses falls.'),
            icon: Ph.buildings,
            action: w('Come closer'),
            onAction: () => map.fly(me != null && metresBetween(me, _at) < 20000 ? me : _at, zoom: 16.2, pitch: 48),
          )
        else if (_loading)
          CalmCard(w('Looking for the houses here'), icon: Ph.buildings)
        else if (_none)
          CalmCard(w('No houses are drawn here, so there is no shade to show.'), icon: Ph.buildings),
        RowsCard([
          YfRow(
            icon: Ph.sunHorizon,
            title: day.alwaysUp
                ? w('The sun stays up all day')
                : day.alwaysDown
                ? w('The sun stays down all day')
                : w('Up {up}, down {down}', {
                    'up': day.rise == null ? '-' : hour(day.rise!),
                    'down': day.set_ == null ? '-' : hour(day.set_!),
                  }),
            detail: day.setAt == null
                ? null
                : w('Goes down in the {where}, at {n}°', {'where': wind(day.setAt!), 'n': day.setAt!.round()}),
          ),
          if (day.goldenEvening != null)
            YfRow(
              icon: Ph.camera,
              title: w('Golden light {span}', {'span': span(day.goldenEvening!)}),
              detail: day.goldenMorning == null ? null : w('In the morning {span}', {'span': span(day.goldenMorning!)}),
            ),
          if (day.dusk != null && day.dawn != null)
            YfRow(
              icon: Ph.moonStars,
              title: w('Light until {t}', {'t': hour(day.dusk!)}),
              detail: w('First light {t}, {n} of daylight', {'t': hour(day.dawn!), 'n': a.time(day.light.toDouble())}),
            ),
          YfRow(
            icon: Ph.moon,
            title: w('Moon {n}% lit', {'n': (moon.lit * 100).round()}),
            detail: [
              moonWord(moon.phase),
              if (moonUp != null) w('up {t}', {'t': hour(moonUp)}),
              if (moonDown != null) w('down {t}', {'t': hour(moonDown)}),
            ].join(', '),
          ),
        ]),
        if (hasPage(ref, '/walk/round'))
          YfQuietButton(
            label: w('A walk in the shade'),
            icon: Ph.personSimpleWalk,
            onPage: true,
            onTap: () => context.push('/walk/round?shade=1'),
          ),
        Text(
          w(
            'The orange lines point to where the sun comes up and goes down. Where no height is mapped, a house counts as one floor.',
          ),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}

String moonWord(YfPhase p) => switch (p) {
  YfPhase.new_ => w('New moon'),
  YfPhase.young => w('Young moon, growing'),
  YfPhase.firstHalf => w('Half moon, growing'),
  YfPhase.growing => w('Growing'),
  YfPhase.full => w('Full moon'),
  YfPhase.shrinking => w('Shrinking'),
  YfPhase.lastHalf => w('Half moon, shrinking'),
  YfPhase.old => w('Old moon, shrinking'),
};
