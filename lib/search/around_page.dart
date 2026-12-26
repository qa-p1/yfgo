import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/hours.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/sky.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/hours.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/weather.dart';
import '../core/words/amounts.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import 'search.dart';

/// One part of the page: a title and a few places, each with a reason where there is one.
class AroundPart {
  const AroundPart(this.title, this.places, {this.why = const {}});
  final String title;
  final List<YfNear> places;
  final Map<int, String> why;
}

/// The hour by the sun of the place, for rules.
enum DayTime { night, morning, day, lateDay, evening }

DayTime dayTimeAt(Point at, int now) {
  final s = yfSunDay(
    lon: at.$1,
    lat: at.$2,
    date: yfDateAt(lon: at.$1, lat: at.$2, when: now),
  );
  final hour = ((now + OpenHours.zone(at.$1, at.$2, now)) ~/ 3600) % 24;
  final set = s.set_, rise = s.rise;
  if (set != null && now > set) return hour >= 22 || hour < 4 ? DayTime.night : DayTime.evening;
  if (rise != null && now < rise && hour < 6) return DayTime.night;
  if (hour < 11) return DayTime.morning;
  if (set != null && set - now < 2.5 * 3600) return DayTime.lateDay;
  return hour >= 22 || hour < 4 ? DayTime.night : DayTime.day;
}

/// The one sentence at the top.
String aroundTitle(Point at, int now, Amounts a, {WeatherHour? wet}) {
  final z = OpenHours.zone(at.$1, at.$2, now);
  final s = yfSunDay(
    lon: at.$1,
    lat: at.$2,
    date: yfDateAt(lon: at.$1, lat: at.$2, when: now),
  );
  if (wet != null && wet.when > now) return w('Rain from about {t}.', {'t': a.hour(wet.when, zone: z)});
  if (wet != null) return w('It rains. Somewhere dry?');
  final g = s.goldenEvening;
  return switch (dayTimeAt(at, now)) {
    DayTime.night => w('Open at this hour.'),
    DayTime.morning => w('Good morning.'),
    DayTime.day => s.set_ == null ? w('What is near.') : w('Light until {t}.', {'t': a.hour(s.set_!, zone: z)}),
    DayTime.lateDay when g != null && now >= g.from => w('Golden light until {t}.', {'t': a.hour(s.set_!, zone: z)}),
    DayTime.lateDay => w('Sunset at {t}.', {'t': a.hour(s.set_!, zone: z)}),
    DayTime.evening => w('Good evening.'),
  };
}

/// Works out the parts from the hour, the weather and what the person usually opens.
Future<List<AroundPart>> aroundParts(
  YfIndex index,
  Point at,
  int now, {
  bool rain = false,
  bool hot = false,
  List<Recent> usual = const [],
  required Amounts amounts,
}) async {
  final time = dayTimeAt(at, now);
  Future<List<YfNear>> of(List<String> kinds, {double within = 2500, int most = 30, bool open = true}) => index.near(
    lon: at.$1,
    lat: at.$2,
    only: YfFilter(flags: const [], open: open, kinds: kinds),
    within: within,
    most: most,
    when: now,
  );
  // Where hardly any place says when it is open, those that are not known to be closed are taken, and that is said.
  Future<(List<YfNear>, bool)> openOnes(List<String> kinds, {double within = 2500}) async {
    final l = await of(kinds, within: within);
    if (l.length > 1) return (l, true);
    final any = await of(kinds, within: within, open: false);
    return (any.where((n) => !closedNow(n.place, when: now)).toList(), false);
  }

  // The nearest one of a chain stands for all.
  final seen = <String>{};
  List<YfNear> first(List<YfNear> l, int n) =>
      l.where((x) => x.place.name.isNotEmpty && seen.add(x.place.name.toLowerCase())).take(n).toList();
  // Known things first, with nearer ones worth more.
  List<YfNear> known(List<YfNear> l) =>
      l..sort((a, b) => (b.place.known - b.metres / 9000).compareTo(a.place.known - a.metres / 9000));

  final out = <AroundPart>[];
  final hour = switch (time) {
    DayTime.morning => (w('For the morning'), ['cafe', 'bakery', 'tea']),
    DayTime.day => (w('For now'), ['restaurant', 'cafe', 'fast_food']),
    DayTime.lateDay => (w('For the evening light'), ['park', 'garden', 'viewpoint', 'sight', 'monument']),
    DayTime.evening => (w('For the evening'), ['restaurant', 'cinema', 'theatre', 'bar', 'sweets', 'ice_cream']),
    DayTime.night => (w('Open now, if you need it'), ['pharmacy', 'hospital', 'fuel', 'atm', 'convenience', 'cafe']),
  };
  const sights = ['sight', 'monument', 'fort', 'museum', 'gallery', 'garden', 'viewpoint', 'artwork'];
  if (rain || hot) {
    final dry = known(await of(['museum', 'gallery', 'cinema', 'library', 'mall', 'cafe'], within: 5000, most: 60));
    out.add(AroundPart(rain ? w('Dry places') : w('Cool places'), first(dry, 4)));
  } else if (time == DayTime.day || time == DayTime.lateDay || time == DayTime.morning) {
    final l = known(await of(sights, within: 6000, most: 80, open: false)).where((n) => !closedNow(n.place, when: now));
    final s = yfSunDay(
          lon: at.$1,
          lat: at.$2,
          date: yfDateAt(lon: at.$1, lat: at.$2, when: now),
        ),
        set = s.set_;
    final z = OpenHours.zone(at.$1, at.$2, now), good = first(l.where((n) => n.place.known > 0.12).toList(), 3);
    out.add(
      AroundPart(
        time == DayTime.morning ? w('Worth it today') : w('Worth it before dark'),
        good,
        why: {
          if (time == DayTime.lateDay && set != null)
            for (final n in good)
              // On foot, and a little before the sun goes.
              if (set - 2700 - n.metres * 1.35 / 1.25 > now)
                n.place.id: w('Leave by {t} for the best light', {
                  't': amounts.hour((set - 2700 - n.metres * 1.35 / 1.25).round(), zone: z),
                }),
        },
      ),
    );
  }
  final (fit, sure) = await openOnes(hour.$2);
  out.add(AroundPart(time == DayTime.night && !sure ? w('Perhaps open now, call first') : hour.$1, first(fit, 4)));

  // What the person opens most, by kind.
  final kinds = <String, int>{};
  for (final r in usual) {
    final k = r.spot?.kind;
    if (k != null && k != 'place' && k != 'street') kinds[k] = (kinds[k] ?? 0) + r.times;
  }
  final top = (kinds.entries.where((e) => e.value > 1).toList()..sort((a, b) => b.value.compareTo(a.value))).take(2);
  if (top.isNotEmpty) {
    out.add(
      AroundPart(
        w('What you usually look for'),
        first((await openOnes([for (final e in top) e.key], within: 5000)).$1, 3),
      ),
    );
  }
  const daily = ['cafe', 'restaurant', 'market', 'park', 'pharmacy', 'supermarket'];
  final open = await of(daily, within: 1500);
  final known5 = first(open.where((n) => openNow(n.place, when: now)).toList(), 5);
  if (known5.length > 1) {
    out.add(AroundPart(w('Open and close to you'), known5));
  } else {
    // Few places here say when they are open. Then what is near is shown, and nobody says that it is open.
    final any = (await of(daily, within: 1500, open: false)).where((n) => !closedNow(n.place, when: now)).toList();
    out.add(AroundPart(w('Close to you, hours not known'), [...known5, ...first(any, 5)]));
  }
  return out.where((p) => p.places.isNotEmpty).toList();
}

/// Around me: a calm page of what is near, for the hour, the weather and the person.
class AroundPage extends ConsumerStatefulWidget {
  const AroundPage({super.key});
  @override
  ConsumerState<AroundPage> createState() => _AroundPageState();
}

/// More cards of this page, from other folders: the weather, a surprise. `lib/app.dart` fills it.
final aroundCards = Provider<List<Widget>>((ref) => const []);

class _AroundPageState extends ConsumerState<AroundPage> with OnMap {
  List<AroundPart>? _parts;
  AppFailure? _failure;
  Point? _for;
  int _when = 0;
  int _turn = 0;

  @override
  List<String> get overlays => const ['pins', 'dots'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Point get _at => ref.read(meProvider).at ?? hands.middle;

  Future<void> _ask() async {
    final turn = ++_turn, at = _at;
    _for = at;
    _when = Clock.unix;
    try {
      // Where nothing is saved, the places around come from the world files.
      await for (final i in ref.read(areaOnlineProvider).growing(at)) {
        if (!mounted) return;
        final index = i ?? (await ref.read(engineProvider.future)).index;
        if (!mounted) return;
        final now = ref.read(weatherProvider(weatherAt(at))).value?.now;
        final usual = ref.read(setting(learnSetting)) ? ref.read(recentsProvider) : const <Recent>[];
        final amounts = ref.read(amountsProvider);
        final l = index == null
            ? const <AroundPart>[]
            : await aroundParts(
                index,
                at,
                _when,
                rain: now?.wet ?? false,
                hot: (now?.feels ?? 0) > 37,
                usual: usual,
                amounts: amounts,
              );
        if (!mounted || turn != _turn) return;
        setState(() {
          _parts = l;
          _failure = null;
        });
        redraw();
      }
    } on Object catch (e) {
      if (mounted && turn == _turn) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  void drawOnMap() {
    showSpots(hands, [
      for (final p in _parts ?? const <AroundPart>[])
        for (final n in p.places) Spot.of(n.place),
    ], pins: 20);
    // Back on this page after a while it looks again.
    if (_parts != null && Clock.unix - _when > 600) _ask();
  }

  static const _chips = [
    'cafe',
    'restaurant',
    'park',
    'museum',
    'market',
    'atm',
    'pharmacy',
    'toilets',
    'water',
    'fuel',
    'charging',
    'worship',
    'hotel',
  ];

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), here = ref.watch(meProvider.select((m) => m.at)), at = here ?? hands.middle;
    final weather = ref.watch(weatherProvider(weatherAt(at)));
    ref.listen(meProvider, (_, n) {
      if (n.at != null && (_for == null || metresBetween(n.at!, _for!) > 400)) _ask();
    });
    ref.listen(weatherProvider(weatherAt(at)), (old, n) {
      if (n.value?.now != null && old?.value == null) _ask();
    });
    final parts = _parts;
    return MapPage(
      head: Semantics(
        header: true,
        child: SizedBox(
          width: double.infinity,
          child: Text(
            aroundTitle(at, Clock.unix, a, wet: _rainSoon(weather.value)),
            style: YfType.headline.copyWith(color: context.yf.ink),
          ),
        ),
      ),
      children: [
        _WeatherCard(at: at, weather: weather),
        SizedBox(
          height: YfSize.minTap,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: _chips.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) => MapChip(
              icon: Kinds.of(_chips[i]).icon,
              label: Kinds.of(_chips[i]).title,
              onTap: () => Search.near(context, _chips[i]),
            ),
          ),
        ),
        if (here == null)
          CalmCard(
            w('This is around the middle of the map.'),
            icon: Ph.gpsFix,
            detail: w('yfgo does not know where you are.'),
            action: w('Find me'),
            onAction: () async {
              await ref.read(meProvider.notifier).ask();
              await _ask();
            },
          ),
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info, action: w('Try again'), onAction: _ask),
        if (parts == null && _failure == null) ...const [RowsComing(rows: 3), RowsComing(rows: 3)],
        if (parts != null && parts.isEmpty)
          CalmCard(
            w('Nothing is saved around here.'),
            icon: Ph.mapTrifold,
            detail: w('Save this area to see what is near, also without internet.'),
            action: hasPage(ref, '/offline') ? w('Offline maps') : null,
            onAction: () => context.push('/offline'),
          ),
        for (final p in parts ?? const <AroundPart>[]) ...[
          YfSection(p.title),
          RowsCard([
            for (final n in p.places)
              PlaceRow(
                Spot.of(n.place),
                metres: n.metres,
                said: p.why[n.place.id],
                onTap: () {
                  ref.read(recents).add(spot: Spot.of(n.place));
                  Place.open(context, Spot.of(n.place));
                },
              ),
          ]),
        ],
        RowsCard([
          PlainRow(
            lead: const YfBadge(Ph.firstAidKit),
            title: PlainRow.titleText(context, w('Nearest help')),
            under: PlainRow.underText(context, w('Hospital, police, pharmacy, toilet, water, cash')),
            onTap: () => context.push('/nearest'),
          ),
          for (final (route, icon, title, under) in [
            ('/surprise', Ph.shuffle, w('Take me anywhere'), w('One good place you have not seen')),
            ('/planes', Ph.airplane, w('What is above you'), w('Planes, live')),
            ('/warnings', Ph.warning, w('Warnings'), w('Storms, floods and earthquakes near you')),
          ])
            if (hasPage(ref, route))
              PlainRow(
                lead: YfBadge(icon),
                title: PlainRow.titleText(context, title),
                under: PlainRow.underText(context, under),
                onTap: () => context.push(route),
              ),
        ]),
        ...ref.watch(aroundCards),
      ],
    );
  }

  static WeatherHour? _rainSoon(Forecast? f) {
    final now = Clock.unix;
    return f?.hours.where((h) => h.wet && h.when + 3600 > now && h.when < now + 3 * 3600).firstOrNull;
  }
}

class _WeatherCard extends ConsumerWidget {
  const _WeatherCard({required this.at, required this.weather});
  final Point at;
  final AsyncValue<Forecast> weather;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(amountsProvider), h = weather.value?.now, air = weather.value?.now?.air;
    if (weather.isLoading && !weather.hasValue) return const RowsComing(rows: 1);
    if (h == null) {
      final e = weather.error;
      return RowsCard([
        PlainRow(
          lead: const YfBadge(PhFill.cloudSlash),
          title: PlainRow.titleText(context, w('The weather is not known')),
          under: PlainRow.underText(
            context,
            e is OnlyOffline ? w('"Only offline" is on.') : w('It needs the internet.'),
          ),
        ),
      ]);
    }
    final sun = yfSun(lon: at.$1, lat: at.$2, when: Clock.unix);
    final (say, icon) = skySays(h.code, night: sun.height < -2);
    final hot = air != null && air > 80;
    return RowsCard([
      PlainRow(
        lead: YfBadge(icon),
        title: PlainRow.titleText(
          context,
          [
            if (h.heat != null) a.heat(h.heat!),
            say,
            if (h.wind != null) w('wind {n} {unit}', {'n': a.speed(h.wind!), 'unit': a.speedWord}),
          ].join(', '),
        ),
        under: air == null
            ? PlainRow.underText(context, w('{who}, for this part of town', {'who': weather.value!.from}))
            : PlainRow.underText(
                context,
                hot
                    ? w('Air is {how}, {n}. Choose streets away from the big roads.', {
                        'how': airSays(air),
                        'n': air.round(),
                      })
                    : w('Air is {how}, {n}', {'how': airSays(air), 'n': air.round()}),
                lines: 3,
              ),
        onTap: hasPage(ref, '/weather') ? () => context.push('/weather') : null,
      ),
    ]);
  }
}
