import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/learn.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../search/search.dart';
import '../world/regions.dart';
import '../world/ride_view.dart';
import '../world/rides.dart';
import '../world/ways.dart';
import 'advice.dart';
import 'charge_card.dart';
import 'directions.dart';
import 'fare_page.dart';
import 'heights_card.dart';
import 'steps_card.dart';
import 'trip.dart';
import 'way_on_map.dart';
import 'ways_view.dart';
import 'when_page.dart';
import 'words.dart';

/// Shows a failure in one card: a plain sentence, and what helps.
class FailureCard extends StatelessWidget {
  const FailureCard(this.failure, {super.key, this.onAgain});
  final AppFailure failure;
  final VoidCallback? onAgain;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(failure.say, style: YfType.strong.copyWith(color: p.ink)),
          if (failure.onFix != null)
            YfQuietButton(label: failure.fix ?? w('Try again'), onTap: failure.onFix)
          else if (onAgain != null)
            YfQuietButton(label: w('Try again'), icon: Ph.arrowClockwise, onTap: onAgain),
        ],
      ),
    );
  }
}

/// From and to, the kinds of travel with their times, up to three ways with one reason each, and the steps.
class DirectionsPage extends ConsumerStatefulWidget {
  const DirectionsPage({super.key, required this.ask, this.then});
  final DirectionsAsk ask;

  /// A page that opens over this one as soon as there is a way: the stops or the fare.
  final String? then;
  @override
  ConsumerState<DirectionsPage> createState() => _DirectionsPageState();
}

class _DirectionsPageState extends ConsumerState<DirectionsPage> with OnMap {
  static int _pages = 0;
  late final TripKey _key = TripKey(++_pages, widget.ask);
  Object? _drawn;

  TripNow get _trip => ref.read(tripProvider(_key).notifier);

  @override
  List<String> get overlays => const ['route', 'alts', 'dots', 'pins', 'lines', 'area'];

  @override
  void drawOnMap() {
    _drawn = null;
    _draw(ref.read(tripProvider(_key)));
  }

  /// A tap on a grey line takes that way.
  @override
  bool onMapTap(MapTap t) {
    // Held on the line, a finger pulls it and drops no pin.
    if (t.long) {
      final way = ref.read(tripProvider(_key)).way, o = hands.onScreen(t.at);
      return way != null && o != null && overLine(hands, way, o);
    }
    for (final x in t.what) {
      if (x.layer == 'alts' && x.about['i'] is num) {
        _trip.choose((x.about['i']! as num).toInt());
        return true;
      }
    }
    return false;
  }

  void _draw(TripView v) {
    final way = v.way, ride = v.ride;
    final now = (way, ride, v.now.ways.length, v.to.at, v.stops.length, context.yf.accent);
    if (now == _drawn) return;
    final fit = v.pulled == null && (way != null || ride != null) && (_drawn as dynamic)?.$1 != way || _drawn == null;
    _drawn = now;
    drawWays(
      hands,
      context.yf,
      way: way,
      ride: ride,
      others: v.pulled == null ? v.now.ways : const [],
      to: v.to,
      stops: [
        for (final s in v.stops)
          if (!s.silent) s.spot,
      ],
    );
    if (v.pulled != null || !fit) return;
    hands.follow.value = Follow.off;
    if (way != null) {
      hands.fit([...way.line, v.to.at]);
    } else if (ride != null) {
      hands.fit([for (final x in ride.parts) ...x.line, v.to.at]);
    } else {
      final from = _trip.start;
      hands.fit([?from, v.to.at]);
    }
  }

  Future<void> _start(TripView v) async {
    final ride = v.ride;
    if (ride != null) {
      setOff(ref.read(settingsProvider.notifier), Clock.unix);
      ref.read(learnProvider).went(v.to, from: _trip.start, by: YfBy.transit);
      await context.push('/ride', extra: (ride, v.to));
      return;
    }
    final going = _trip.going();
    if (going == null) return;
    // From another place than here there is nothing to follow. The way is only looked at.
    if (!mounted) return;
    final me = ref.read(meProvider);
    if (me.no != NoHere.none) await ref.read(meProvider.notifier).ask();
    if (!mounted) return;
    setOff(ref.read(settingsProvider.notifier), Clock.unix);
    ref.read(learnProvider).went(v.to, from: _trip.start, by: going.way.about.by);
    await context.push('/guide', extra: going);
  }

  Future<void> _pick(String title, void Function(Spot s) then) async {
    final s = await Search.pick(context, title: title);
    if (!mounted) return;
    if (s != null) then(s);
  }

  bool _asked = false;

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(tripProvider(_key)), p = context.yf, m = ref.watch(amountsProvider);
    final now = v.now, seconds = v.seconds;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !onTop) return;
      _draw(v);
      // `go`: guidance starts by itself as soon as there is a way.
      if (widget.ask.go && !_asked && !now.busy && seconds != null) {
        _asked = true;
        _start(v);
      }
      if (widget.then case final page? when !_asked && !now.busy && v.way != null) {
        _asked = true;
        final Object extra = page == '/directions/fare' ? (v.way!, v.to.title, _trip.start!) : _key;
        context.push(page, extra: extra);
      }
    });
    final advice = ref.watch(adviceProvider(_key)).value;
    final leave = seconds == null ? null : _trip.leaving(seconds);
    final silent = v.stops.any((s) => s.silent);
    final here = v.from == null;
    final shade = v.way == null || v.way!.about.wish != YfWish.shade
        ? null
        : ref.watch(shadySidesProvider((v.way!, leave ?? 0))).value;
    return MapPage(
      onMap: PullLine(
        map: hands,
        way: v.way,
        onGrab: (at) => _trip.grab(at),
        onPull: (at) => _trip.pull(at),
        onLetGo: (at) => _trip.letGo(at),
        onLeave: () => _trip.leaveIt(),
      ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          PageTop(
            w('Directions'),
            actions: [
              YfIconButton(
                icon: Ph.slidersHorizontal,
                label: w('Avoid'),
                onTap: () => context.push('/directions/avoid', extra: _key),
              ),
              YfIconButton(
                icon: Ph.path,
                label: w('Best order for many stops'),
                onTap: () => context.push('/directions/stops', extra: _key),
              ),
            ],
          ),
          _Ends(
            trip: v,
            onFrom: () => _pick(w('Where do you start?'), (s) => _trip.from(s)),
            onHere: here ? null : () => _trip.from(null),
            onTo: () => _pick(w('Where to?'), (s) => _trip.to(s)),
            onStop: () => _pick(w('Add a stop'), (s) => _trip.addStop(s)),
            onRemove: (i) => _trip.removeStop(i),
            onTurn: () => _trip.turnAround(),
          ),
          TravelRow(trip: v, onTap: (t) => _trip.travel(t)),
        ],
      ),
      bottom: seconds == null
          ? null
          : Row(
              spacing: 8,
              children: [
                Expanded(
                  child: YfPrimaryButton(
                    label: v.ride != null ? w('Go, and wake me') : w('Start'),
                    icon: v.ride != null ? Ph.bell : PhFill.navigationArrow,
                    trailing: w('there at {time}', {'time': m.hour(v.ride?.arrive ?? leave! + seconds.round())}),
                    onTap: () => _start(v),
                  ),
                ),
              ],
            ),
      children: [
        if (v.when.kind == WhenKind.arrive && seconds != null)
          YfCard(
            child: YfRow(
              icon: Ph.sneakerMove,
              title: w('Leave at {time}', {'time': m.hour(_trip.door(seconds))}),
              detail: w('To be there by {time}', {'time': m.hour(v.when.at)}),
            ),
          ),
        if (advice != null) _AdviceCard(advice: advice, trip: v, onDo: () => _follow(advice)),
        if (now.empty && now.busy) ...[
          for (var i = 0; i < 2; i++)
            const YfCard(
              child: SizedBox(
                height: 44,
                child: Row(
                  spacing: 20,
                  children: [
                    Shape(width: 56, height: 22),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [Shape(width: 150), Shape(width: 100, height: 11)],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ] else if (now.empty && now.failure != null)
          FailureCard(now.failure!, onAgain: now.failure!.code == 'net' ? _trip.find : null),
        for (final (i, x) in now.ways.indexed) WayCard(way: x, on: identical(x, v.way), onTap: () => _trip.choose(i)),
        for (final (i, x) in now.rides.indexed)
          RideCard(ride: x, on: identical(x, v.ride), onTap: () => _trip.choose(i)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            spacing: 8,
            children: [
              MapChip(
                icon: Ph.clock,
                on: v.when.kind != WhenKind.now,
                label: switch (v.when.kind) {
                  WhenKind.now => w('Leave now'),
                  WhenKind.leave => w('Leave at {time}', {'time': m.hour(v.when.at)}),
                  WhenKind.arrive => w('There by {time}', {'time': m.hour(v.when.at)}),
                },
                onTap: () => context.push('/directions/when', extra: _key),
              ),
              if (v.way != null)
                MapChip(
                  icon: Ph.coffee,
                  label: w('On the way'),
                  onTap: () async {
                    final way = v.way!;
                    final s = await Search.along(
                      context,
                      AlongAsk(line: way.line, to: v.to.at, by: way.about.by, pick: true),
                    );
                    if (mounted && s != null) _trip.addStop(s);
                  },
                ),
              if (v.travel == Travel.car && v.way != null && _fuelList(ref))
                MapChip(
                  icon: Ph.gasPump,
                  label: w('Cheapest fuel'),
                  onTap: () async {
                    final s = await context.push<Spot>('/fuel', extra: v.way!.line);
                    if (mounted && s != null) _trip.addStop(s);
                  },
                ),
              if (silent) MapChip(icon: Ph.arrowCounterClockwise, label: w('Undo the bend'), onTap: _trip.straighten),
              if (v.way != null)
                MapChip(
                  icon: Ph.cloudRain,
                  label: w('Rain'),
                  onTap: () => context.push('/rain', extra: (v.way!, leave ?? 0)),
                ),
              if (v.way != null)
                MapChip(
                  icon: Ph.export,
                  label: w('Send or save'),
                  onTap: () => context.push(
                    '/directions/files',
                    extra: (v.way!, v.to.title, [for (final s in v.stops) s.spot], v.to),
                  ),
                ),
            ],
          ),
        ),
        if (v.travel == Travel.car && v.way != null)
          ChargeCard(
            way: v.way!,
            onPlan: () async {
              final l = await context.push<List<Spot>>('/charging', extra: (_trip.question(), v.to));
              if (mounted && l != null && l.isNotEmpty) _trip.stops([for (final s in l) TripStop(s, fixed: true)]);
            },
          ),
        if (v.travel == Travel.metro) _RideWishes(onChanged: _trip.find),
        if (v.travel == Travel.bike)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in riders)
                MapChip(
                  icon: r.icon,
                  label: r.name,
                  on: ref.watch(setting(bikeSetting)) == r.id,
                  onTap: () {
                    ref.read(settingsProvider.notifier).put(bikeSetting, r.id);
                    _trip.find();
                  },
                ),
            ],
          ),
        if (v.travel == Travel.walk || v.travel == Travel.bike) _Wishes(trip: v, onWish: (x) => _trip.wish(x)),
        if (v.way case final way?) ...[HeightsCard(way: way), StepsCard(way: way, shade: shade ?? const [])],
        if (v.ride case final ride?)
          YfCard(
            child: RideSteps(ride, to: v.to.title, onSee: (x) => hands.fit(x.line)),
          ),
        SideBySide(trip: v, onTap: (t) => _trip.travel(t)),
        TaxiCard(trip: v, from: _trip.start),
        if (v.ride?.guessed ?? false)
          Text(
            w(
              'Nobody publishes a timetable here. Lines and stations are from OpenStreetMap, and the minutes are worked out. Look up the first and the last train.',
            ),
            style: YfType.caption.copyWith(color: p.inkSoft),
          )
        else if (_credit(v) case final String c)
          Text(w('This way is from {name}.', {'name': c}), style: YfType.caption.copyWith(color: p.inkSoft)),
        if (v.way != null)
          Text(
            w('Hold the line on the map and pull it to bend the way.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }

  /// Countries whose prices are public. The list itself is with the vehicles.
  static bool _fuelList(WidgetRef ref) =>
      const {'AT', 'DE', 'ES', 'FR', 'IT'}.contains(ref.watch(setting(countrySetting))) &&
      !ref.watch(vehicleProvider(YfBy.car)).electric;

  static String? _credit(TripView v) {
    final c = v.way?.from ?? v.ride?.from ?? '';
    return c.isEmpty ? null : c;
  }

  void _follow(Advice a) {
    if (a.instead case final s?) return _trip.to(s);
    if (a.travel case final t?) return _trip.travel(t);
    if (a.wish case final x?) _trip.wish(x);
  }
}

/// The shade on both sides of the parts of a way at a moment.
final shadySidesProvider = FutureProvider.autoDispose.family<List<YfShadySides>, (Way, int)>((ref, k) async {
  final roads = (await ref.watch(engineProvider.future)).roads;
  return k.$1.from.isNotEmpty || roads == null ? const [] : roads.shadySides(way: k.$1.core, when: k.$2);
});

class _Ends extends StatelessWidget {
  const _Ends({
    required this.trip,
    required this.onFrom,
    required this.onHere,
    required this.onTo,
    required this.onStop,
    required this.onRemove,
    required this.onTurn,
  });
  final TripView trip;
  final VoidCallback onFrom, onTo, onStop, onTurn;
  final VoidCallback? onHere;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    Widget line(IconData icon, Color c, String text, String label, VoidCallback? onTap, [Widget? end]) => YfPress(
      radius: YfRadii.badge,
      onTap: onTap,
      label: '$label: $text',
      child: ExcludeSemantics(
        excluding: end == null,
        child: SizedBox(
          height: YfSize.minTap,
          child: Row(
            spacing: 14,
            children: [
              Icon(icon, size: 19, color: c),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: YfType.strong.copyWith(color: p.ink),
                ),
              ),
              ?end,
            ],
          ),
        ),
      ),
    );
    final lined = Divider(color: p.line, height: 1);
    return YfCard(
      padding: const EdgeInsets.fromLTRB(16, 3, 4, 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              children: [
                line(
                  trip.from == null ? PhFill.gpsFix : PhFill.mapPin,
                  p.accentText,
                  trip.from?.title ?? w('Where I am'),
                  w('From'),
                  onFrom,
                  onHere == null ? null : YfIconButton(icon: Ph.gpsFix, label: w('Start where I am'), onTap: onHere),
                ),
                lined,
                for (final (i, s) in trip.stops.indexed)
                  if (!s.silent) ...[
                    line(
                      Ph.circle,
                      p.inkSoft,
                      s.spot.title,
                      w('Stop'),
                      null,
                      YfIconButton(
                        icon: Ph.x,
                        label: w('Remove {place}', {'place': s.spot.title}),
                        onTap: () => onRemove(i),
                      ),
                    ),
                    lined,
                  ],
                line(PhFill.flagCheckered, p.accentText, trip.to.title, w('To'), onTo),
              ],
            ),
          ),
          Column(
            children: [
              YfIconButton(icon: Ph.arrowsDownUp, label: w('Turn around'), onTap: onTurn),
              YfIconButton(icon: Ph.plus, label: w('Add a stop'), onTap: onStop),
            ],
          ),
        ],
      ),
    );
  }
}

class _AdviceCard extends ConsumerWidget {
  const _AdviceCard({required this.advice, required this.trip, required this.onDo});
  final Advice advice;
  final TripView trip;
  final VoidCallback onDo;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, a = advice, m = ref.watch(amountsProvider);
    final button = a.instead != null
        ? w('{place} is open, {way} from there', {'place': a.instead!.title, 'way': howFar(trip.to, a.instead!, m)})
        : (a.travel != null ? travelName(a.travel!) : (a.wish != null ? w('Show it') : null));
    final bad = a.key == 'hours';
    return YfCard(
      color: bad ? p.warnSoft : p.accentSoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 12,
            children: [
              Icon(bad ? Ph.clockCountdown : Ph.lightbulb, size: 22, color: bad ? p.warn : p.accentText),
              Expanded(
                child: Text(a.text, style: YfType.strong.copyWith(color: bad ? p.warn : p.accentText)),
              ),
            ],
          ),
          if (button != null) YfQuietButton(label: button, onTap: onDo, onPage: true),
        ],
      ),
    );
  }
}

class _Wishes extends StatelessWidget {
  const _Wishes({required this.trip, required this.onWish});
  final TripView trip;
  final ValueChanged<YfWish> onWish;
  @override
  Widget build(BuildContext context) {
    final all = [
      (YfWish.shade, Ph.sun, w('Shade')),
      (YfWish.quiet, Ph.leaf, w('Quiet')),
      (YfWish.lit, Ph.lightbulb, w('Lit')),
      (YfWish.noSteps, Ph.stairs, w('No stairs')),
      (YfWish.newStreets, Ph.sparkle, w('New streets')),
      (YfWish.cleanAir, Ph.wind, w('Clean air')),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (x, icon, text) in all)
          if (TripNow.wishFits(x, trip.travel))
            MapChip(icon: icon, label: text, on: trip.wish == x, onTap: () => onWish(x)),
      ],
    );
  }
}

/// What matters in metro and bus: time, changes, walking or the price, and a bicycle at one end.
class _RideWishes extends ConsumerWidget {
  const _RideWishes({required this.onChanged});
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.read(settingsProvider.notifier);
    final care = ref.watch(setting(careSetting));
    final first = ref.watch(setting(bikeFirst)), last = ref.watch(setting(bikeLast));
    void set(void Function() f) {
      f();
      onChanged();
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (k, t) in [
          ('time', w('Quickest')),
          ('changes', w('Fewer changes')),
          ('walking', w('Less walking')),
          ('price', w('Cheapest')),
        ])
          MapChip(label: t, on: care == k, onTap: () => set(() => s.put(careSetting, k))),
        MapChip(
          icon: Ph.bicycle,
          label: w('Cycle to the station'),
          on: first,
          onTap: () => set(() => s.put(bikeFirst, !first)),
        ),
        MapChip(
          icon: Ph.bicycle,
          label: w('Cycle from the station'),
          on: last,
          onTap: () => set(() => s.put(bikeLast, !last)),
        ),
        MapChip(
          icon: Ph.bus,
          label: w('No bus'),
          on: ref.watch(setting(withoutSetting)).contains('bus'),
          onTap: () => set(() {
            final l = [...s.get(withoutSetting)];
            l.contains('bus') ? l.remove('bus') : l.add('bus');
            s.put(withoutSetting, l);
          }),
        ),
      ],
    );
  }
}
