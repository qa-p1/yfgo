import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/learn.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import '../world/rides.dart';
import '../world/ways.dart';
import 'directions.dart';

/// How the person went last time, by the names of [Travel]. Empty before the first time.
const travelSetting = Setting('way.travel', '');

enum WhenKind { now, leave, arrive }

/// When the trip is.
class WhenGo {
  const WhenGo([this.kind = WhenKind.now, this.at = 0]);
  final WhenKind kind;

  /// Unix seconds of the start or the arrival.
  final int at;
}

class TripStop {
  const TripStop(this.spot, {this.silent = false, this.fixed = false});
  final Spot spot;

  /// It only bends the line: the person pulled it there.
  final bool silent;

  /// It keeps its place when the best order is looked for.
  final bool fixed;
}

/// What was found for one kind of travel.
class Found {
  const Found({this.busy = false, this.ways = const [], this.rides = const [], this.failure});
  final bool busy;
  final List<Way> ways;
  final List<Ride> rides;
  final AppFailure? failure;

  int get length => ways.length + rides.length;
  bool get empty => ways.isEmpty && rides.isEmpty;

  /// The time of the best one.
  double? get seconds => ways.firstOrNull?.seconds ?? rides.firstOrNull?.seconds.toDouble();
}

class TripView {
  const TripView({
    this.from,
    required this.to,
    this.stops = const [],
    this.travel = Travel.car,
    this.wish = YfWish.fast,
    this.when = const WhenGo(),
    this.found = const {},
    this.chosen = 0,
    this.pulled,
  });

  /// Null is where you are.
  final Spot? from;
  final Spot to;
  final List<TripStop> stops;
  final Travel travel;
  final YfWish wish;
  final WhenGo when;
  final Map<Travel, Found> found;
  final int chosen;

  /// The line while a finger pulls it.
  final Way? pulled;

  Found get now => found[travel] ?? const Found(busy: true);
  Way? get way => pulled ?? (chosen < now.ways.length ? now.ways[chosen] : now.ways.firstOrNull);
  Ride? get ride =>
      now.ways.isNotEmpty ? null : (chosen < now.rides.length ? now.rides[chosen] : now.rides.firstOrNull);
  double? get seconds => way?.seconds ?? ride?.seconds.toDouble();

  TripView copy({
    Spot? Function()? from,
    Spot? to,
    List<TripStop>? stops,
    Travel? travel,
    YfWish? wish,
    WhenGo? when,
    Map<Travel, Found>? found,
    int? chosen,
    Way? Function()? pulled,
  }) => TripView(
    from: from == null ? this.from : from(),
    to: to ?? this.to,
    stops: stops ?? this.stops,
    travel: travel ?? this.travel,
    wish: wish ?? this.wish,
    when: when ?? this.when,
    found: found ?? this.found,
    chosen: chosen ?? this.chosen,
    pulled: pulled == null ? this.pulled : pulled(),
  );
}

/// The trip of one page of directions, by the number of the page. Going back finds the trip before as it was.
final tripProvider = NotifierProvider.autoDispose.family<TripNow, TripView, TripKey>(TripNow.new);

/// The page a trip belongs to.
class TripKey {
  const TripKey(this.page, this.ask);
  final int page;
  final DirectionsAsk ask;
  @override
  bool operator ==(Object other) => other is TripKey && other.page == page;
  @override
  int get hashCode => page;
}

class TripNow extends Notifier<TripView> {
  TripNow(this.key);
  final TripKey key;

  final Map<Travel, Latest> _ask = {for (final t in Travel.values) t: Latest()};
  final Latest _pull = Latest();
  int _run = 0;
  Point? _started;

  @override
  TripView build() {
    final ask = key.ask;
    ref.onDispose(() {
      for (final a in [..._ask.values, _pull]) {
        a.stop();
      }
    });
    final from = ask.from?.at ?? ref.read(meProvider).at;
    final t = ask.by != null ? travelOf(ask.by!) : _usual(from, ask.to.at);
    Future.microtask(find);
    // The first position may come after the page. A new one does not move a way that is looked at.
    ref.listen(meProvider.select((m) => m.at != null), (_, there) {
      if (there && state.from == null && _started == null) find();
    });
    ref.listen(engineProvider, (old, e) {
      // Streets came that were not there. A way of this device that is looked at stays as it is.
      final has = state.now.ways.isNotEmpty && state.now.ways.every((w) => w.from.isEmpty);
      if (e.hasValue && old?.value != e.value && !has) find();
    });
    return TripView(
      from: ask.from,
      to: ask.to,
      stops: [for (final s in ask.stops) TripStop(s)],
      travel: t,
      wish: ask.wish ?? YfWish.fast,
    );
  }

  Travel _usual(Point? from, Point to) {
    final last = Travel.values.asNameMap()[ref.read(settingsProvider.notifier).get(travelSetting)];
    if (from != null && metresBetween(from, to) < 1000) return last == Travel.bike ? Travel.bike : Travel.walk;
    return last == Travel.walk ? Travel.car : last ?? Travel.car;
  }

  /// Where it starts: the chosen place, or where the person is.
  Point? get start => state.from?.at ?? ref.read(meProvider).at;

  /// When it starts, as far as it is known before the way is.
  int leaving([double? seconds]) => switch (state.when.kind) {
    WhenKind.now => Clock.unix,
    WhenKind.leave => state.when.at,
    WhenKind.arrive => state.when.at - (seconds ?? _guess()).round(),
  };

  /// When to leave the door for "arrive by": the usual delay of the person is counted in.
  int door(double seconds) => leaving(seconds) - (ref.read(settingsProvider.notifier).get(lateSetting) * 60).round();

  double _guess() {
    final a = start;
    if (a == null) return 1800;
    final speed = switch (state.travel) {
      Travel.car || Travel.moto => 7.0,
      Travel.metro => 6.0,
      Travel.bike => 4.0,
      Travel.walk => 1.2, //
    };
    return metresBetween(a, state.to.at) * 1.3 / speed;
  }

  WayAsk _question(Travel t, Point from, {required int most, List<TripStop>? stops}) {
    final all = stops ?? state.stops;
    final avoid = {...ref.read(settingsProvider.notifier).get(avoidSetting)};
    return WayAsk(
      stops: [from, for (final s in all) s.spot.at, state.to.at],
      silent: all.any((s) => s.silent) ? [false, for (final s in all) s.silent, false] : const [],
      by: byOf(ref, t),
      wish: wishFits(state.wish, t) ? state.wish : YfWish.fast,
      blocked: readAreas(ref.read(settingsProvider.notifier).get(keptAreas)),
      when: leaving(),
      most: most,
      avoid: avoid,
    );
  }

  /// The trip as a question for the one who plans stops to charge.
  WayAsk question() => _question(state.travel, start!, most: 1);

  /// Which wishes there are for a kind of travel.
  static bool wishFits(YfWish w, Travel t) => switch (w) {
    YfWish.fast || YfWish.short || YfWish.quiet => true,
    YfWish.shade || YfWish.lit || YfWish.noSteps => t == Travel.walk,
    YfWish.newStreets => t == Travel.walk || t == Travel.bike,
    YfWish.cleanAir => t != Travel.metro,
  };

  /// Asks for all kinds of travel: first the one that is looked at, with up to three ways, then the best one of the others.
  Future<void> find() async {
    final run = ++_run, from = start;
    if (from == null) {
      state = state.copy(
        found: {
          for (final t in Travel.values)
            t: Found(failure: AppFailure('no-start', w('yfgo does not know where you are. Choose where you start.'))),
        },
      );
      return;
    }
    _started = from;
    state = state.copy(
      chosen: 0,
      pulled: () => null,
      found: {
        for (final t in Travel.values)
          // What was there stays until the new one is, so nothing flickers.
          t: Found(busy: true, ways: state.found[t]?.ways ?? const [], rides: state.found[t]?.rides ?? const []),
      },
    );
    await _one(state.travel, from, run);
    if (run != _run || !ref.mounted) return;
    await Future.wait([
      for (final t in Travel.values)
        if (t != state.travel) _one(t, from, run, most: 1),
    ]);
  }

  Future<void> _one(Travel t, Point from, int run, {int most = 3}) async {
    Found f;
    try {
      if (t == Travel.metro) {
        if (state.stops.any((s) => !s.silent)) {
          throw AppFailure('stops', w('Metro and bus go to one place at a time.'));
        }
        final arrive = state.when.kind == WhenKind.arrive;
        final ask = ref
            .read(rideFinderProvider)
            .ask(
              from,
              state.to.at,
              when: arrive ? state.when.at : leaving(),
              arriveBy: arrive,
              wheels: ref.read(settingsProvider.notifier).get(wheelsSetting),
            );
        f = Found(rides: await _ask[t]!((stop) => ref.read(rideFinderProvider).find(ask, stop)));
      } else {
        f = Found(
          ways: await _ask[t]!((stop) => ref.read(wayFinderProvider).find(_question(t, from, most: most), stop)),
        );
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped) return;
      f = Found(failure: e);
    }
    if (run != _run || !ref.mounted) return;
    state = state.copy(found: {...state.found, t: f});
  }

  // What the page does.

  void travel(Travel t) {
    if (t == state.travel) return;
    ref.read(settingsProvider.notifier).put(travelSetting, t.name);
    final had = state.found[t];
    state = state.copy(travel: t, chosen: 0, pulled: () => null);
    // It was asked for one way only. The others come now.
    final from = start;
    if (from != null && t != Travel.metro && (had == null || !had.busy)) _one(t, from, _run);
  }

  void choose(int i) => state = state.copy(chosen: i, pulled: () => null);

  void wish(YfWish w) {
    state = state.copy(wish: state.wish == w ? YfWish.fast : w);
    find();
  }

  void when(WhenGo w) {
    state = state.copy(when: w);
    find();
  }

  void from(Spot? s) {
    state = state.copy(from: () => s);
    _started = null;
    find();
  }

  void to(Spot s) {
    state = state.copy(to: s);
    find();
  }

  void stops(List<TripStop> l) {
    state = state.copy(stops: l);
    find();
  }

  /// Puts a stop where it costs the least, unless there is an order already that the person made.
  void addStop(Spot s) => stops([...state.stops.where((x) => !x.silent), TripStop(s)]);

  /// All places after the start in another order: the last one is the target.
  void order(List<TripStop> all) {
    if (all.isEmpty) return;
    state = state.copy(stops: all.sublist(0, all.length - 1), to: all.last.spot);
    find();
  }

  void removeStop(int i) => stops([...state.stops]..removeAt(i));

  /// The line lies as yfgo thinks again.
  void straighten() => stops([...state.stops.where((s) => !s.silent)]);

  void turnAround() {
    final me = ref.read(meProvider).at;
    final from =
        state.from ?? (me == null ? null : Spot(at: me, name: w('Where you were'), kind: 'place', source: 'you'));
    if (from == null) return;
    state = state.copy(from: () => state.to, to: from, stops: state.stops.reversed.toList());
    find();
  }

  // Pulling the line.

  /// In which part of the trip a point of the way lies.
  int _part(Way w, double gone) {
    var m = 0.0;
    for (final (i, l) in w.legs.indexed) {
      m += l.metres;
      if (gone < m) return i;
    }
    return w.legs.length - 1;
  }

  List<TripStop> _with(Point p, int part) => [
    ...state.stops.take(part),
    TripStop(Spot(at: p, kind: 'place', source: 'you'), silent: true),
    ...state.stops.skip(part),
  ];

  int? _pulling;

  /// The finger took the line there. False when there is no line to pull.
  bool grab(Point at) {
    final w = state.way;
    if (w == null) return false;
    _pulling = _part(w, w.nearest(at).$1);
    return true;
  }

  /// The finger is here now. A new line comes as quickly as it can be worked out, and only the newest is shown.
  Future<void> pull(Point at) async {
    final part = _pulling, from = start;
    if (part == null || from == null) return;
    final run = _run;
    try {
      final l = await _pull((stop) {
        return ref.read(wayFinderProvider).find(_question(state.travel, from, most: 1, stops: _with(at, part)), stop);
      });
      if (_pulling != null && run == _run && ref.mounted) state = state.copy(pulled: () => l.first);
    } on Object {
      // No street there, or a newer place of the finger: the line stays.
    }
  }

  void letGo(Point at) {
    final part = _pulling;
    _pulling = null;
    _pull.stop();
    if (part != null) stops(_with(at, part));
  }

  void leaveIt() {
    _pulling = null;
    _pull.stop();
    state = state.copy(pulled: () => null);
  }

  /// The whole trip for guidance.
  Going? going() {
    final w = state.way;
    if (w == null) return null;
    return Going(
      way: w,
      to: state.to,
      stops: [
        for (final s in state.stops)
          if (!s.silent) s.spot,
      ],
      avoid: {...ref.read(settingsProvider.notifier).get(avoidSetting)},
    );
  }
}

/// All facts of the target, from the index when they did not come along.
final targetProvider = FutureProvider.autoDispose.family<YfPlace?, (int, Point)>((ref, k) async {
  final index = await ref.read(areaOnlineProvider).best(k.$2);
  return index?.place(id: k.$1, lon: k.$2.$1, lat: k.$2.$2);
});
