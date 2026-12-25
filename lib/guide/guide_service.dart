import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/link/live.dart';
import '../core/bridge/api/guide.dart';
import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/knock.dart';
import '../core/learn.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/running.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/steps.dart';
import '../core/tell.dart';
import '../core/words/money.dart';
import '../core/words/words.dart';
import '../world/area_online.dart';
import '../world/landmarks.dart';
import '../world/online.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import '../core/parked.dart';
import 'traffic.dart';
import 'voice.dart';

/// Warnings before cameras, bumps, schools, sharp bends and railway crossings.
const alertsSetting = Setting('guide.alerts', true);

/// A soft knock when it is faster than the limit.
const tooFastSetting = Setting('guide.tooFast', false);

/// Where a guidance stands. Null in [guideProvider] when there is none.
class GuideView {
  const GuideView({
    required this.going,
    required this.way,
    this.now,
    this.looking = false,
    this.failure,
    this.jam = 0,
    this.since = 0,
    this.version = 0,
  });
  final Going going;

  /// The way that is followed now. After a wrong turn it is another one than at the start.
  final Way way;
  final YfNow? now;

  /// A new way is looked for.
  final bool looking;
  final AppFailure? failure;

  /// Seconds that jams add to what is left, 0 when nothing is known of them.
  final double jam;

  /// When it began, Unix seconds.
  final int since;

  /// Counts the ways, so that the map draws a new one.
  final int version;

  bool get arrived => now?.arrived ?? false;
  int get arrive => (now?.arrive ?? Clock.unix + way.seconds.round()) + jam.round();
  double get secondsLeft => (now?.secondsLeft ?? way.seconds) + jam;
  double get left => now?.left ?? way.metres;

  /// The stops that are still ahead.
  List<Spot> get stopsLeft => going.stops.skip(now?.leg ?? 0).toList();

  GuideView copy({
    Going? going,
    Way? way,
    YfNow? now,
    bool? looking,
    AppFailure? Function()? failure,
    double? jam,
    int? version,
  }) => GuideView(
    going: going ?? this.going,
    way: way ?? this.way,
    now: now ?? this.now,
    looking: looking ?? this.looking,
    failure: failure == null ? this.failure : failure(),
    jam: jam ?? this.jam,
    since: since,
    version: version ?? this.version,
  );
}

final guideProvider = NotifierProvider<GuideNow, GuideView?>(GuideNow.new);

/// Guidance itself. It lives as long as the app and not as long as a page: with the screen off, under other pages, and after
/// the app was killed it goes on from the files in the folder `guide`.
class GuideNow extends Notifier<GuideView?> {
  YfGuide? _guide;
  Timer? _clock;
  double _heard = 0;
  int _saved = 0, _run = 0;
  final List<YfFix> _track = [];
  final List<double> _metres = [], _when = [];
  int _again = 0;
  bool _tooFast = false, _busy = false;
  String _told = '';
  Here? _next;

  static File get _file => Folder.file('guide/going.json');
  static File get _wayFile => Folder.file('guide/way.bin');
  static File get _stateFile => Folder.file('guide/state.txt');

  T _get<T extends Object>(Setting<T> s) => ref.read(settingsProvider.notifier).get(s);

  @override
  GuideView? build() {
    ref.listen(meProvider.select((m) => m.here), (_, h) {
      if (_guide != null && h != null) _here(h);
    });
    // A changed voice or level counts at once.
    ref.listen(settingsProvider, (old, all) {
      final g = _guide;
      if (g == null || old == null) return;
      if (talkLanguage(old) != talkLanguage(all)) {
        rootBundle.loadString('assets/talk/${talkLanguage(all)}.json').then((t) => _guide?.words(words: t));
      }
      g.set_(ways: _ways());
    });
    ref.onDispose(() => _clock?.cancel());
    // Whoever follows the way sees where it goes and when it is done. A new minute is worth a word, a second is not.
    listenSelf((_, v) {
      final old = ref.read(goalProvider), g = v == null || v.arrived ? null : Goal(v.going.to, v.arrive);
      if (g == null ? old != null : old?.to != g.to || (old!.arrive - g.arrive).abs() > 45) {
        Future.microtask(() => ref.mounted ? ref.read(goalProvider.notifier).put(g) : null);
      }
    });
    return null;
  }

  YfGuideWays _ways() {
    final m = ref.read(amountsProvider);
    return YfGuideWays(
      units: m.miles ? (m.yards ? YfUnits.yards : YfUnits.feet) : YfUnits.metres,
      level: YfLevel.values.asNameMap()[_get(levelSetting)] ?? YfLevel.all,
      country: _get(countrySetting),
      alerts: _get(alertsSetting),
    );
  }

  Future<String> _talk() => rootBundle.loadString('assets/talk/${talkLanguage(ref.read(settingsProvider))}.json');

  /// Sets off.
  Future<void> start(Going g) async {
    await _end(keepFiles: true);
    final run = ++_run;
    state = GuideView(going: g, way: g.way, since: Clock.unix);
    ref.read(meProvider.notifier).need(this, Need.guide);
    ref.read(voiceProvider).warm();
    final guide = await YfGuide.start(way: g.way.core, words: await _talk(), ways: _ways());
    if (run != _run) return;
    _begin(guide);
    unawaited(_keepAll());
  }

  void _begin(YfGuide g) {
    _guide = g;
    if (state?.way.travel == Travel.walk) ref.read(stepLearnerProvider).start();
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    ref.read(aheadProvider).along(state!.way.line);
    unawaited(_landmarks());
    unawaited(_foreground());
    unawaited(_traffic());
    final h = ref.read(meProvider).here;
    if (h != null && !h.old) _here(h);
  }

  Future<void> _landmarks() async {
    final g = _guide;
    try {
      if (g == null) return;
      final online = ref.read(areaOnlineProvider);
      final corners = g.corners();
      if (corners.length < 2) return;
      await online.best((corners.first, corners[1]));
      final index = await online.best((corners[corners.length - 2], corners.last));
      if (index == null) return;
      final l = await landmarksAt(index, corners);
      if (g == _guide) await g.landmarks(near: l);
    } on Object catch (e) {
      Log.warn('guide', e); // turns are told without them
    }
  }

  // Positions.

  double _prepared = 0;

  double get _seconds => Clock.now().millisecondsSinceEpoch / 1000;

  void _here(Here h) {
    // One at a time, and only the newest waits: an old place is worth nothing.
    _next = h;
    if (!_busy) _work();
  }

  Future<void> _work() async {
    _busy = true;
    while (_next != null && _guide != null) {
      final h = _next!, g = _guide!;
      _next = null;
      final fix = YfFix(lon: h.at.$1, lat: h.at.$2, when: h.when, off: h.off, speed: h.speed, heading: h.heading);
      _track.add(fix);
      if (_track.length > 12) _track.removeAt(0);
      final street = await _street(g);
      if (g != _guide) continue;
      _heard = _seconds;
      try {
        _now(g.at(fix: fix, street: street), h.when);
      } on YfError catch (e) {
        Log.warn('guide', e.code);
      }
    }
    _busy = false;
  }

  /// The street under the wheels, by the last positions. Null where none is saved.
  Future<YfOn?> _street(YfGuide g) async {
    final v = state;
    if (v == null || v.way.from.isNotEmpty || _track.length < 3) return null;
    final roads = ref.read(engineProvider).value?.roads;
    if (roads == null) return null;
    try {
      return (await roads.matched(track: [..._track], by: v.way.about.by)).on_.lastOrNull;
    } on Object {
      return null;
    }
  }

  void _tick() {
    final g = _guide;
    if (g == null || _busy) return;
    // The sensor was quiet for two seconds: a tunnel, or a place without a view of the sky.
    if (_heard > 0 && _seconds - _heard > 2.2) {
      try {
        _now(g.tick(when: _seconds), _seconds);
      } on YfError catch (e) {
        Log.warn('guide', e.code);
      }
    }
    if (Clock.unix % 240 == 0) unawaited(_traffic());
  }

  void _now(YfNow n, double when) {
    final v = state;
    if (v == null) return;
    final before = v.now;
    state = v.copy(now: n);
    if (n.say case final s?) {
      ref.read(voiceProvider).say(s);
      if (!v.way.about.by.motor || _get(knockSetting)) _knock(s.knock);
      if (_get(watchSetting) && (s.knock == YfKnock.left || s.knock == YfKnock.right)) {
        unawaited(Tell.turn(s.text, _left(n), left: s.knock == YfKnock.left));
      }
    }
    if (n.say != null || before?.turn.index != n.turn.index || _seconds - _prepared > 12) {
      _prepared = _seconds;
      if (_guide case final g?) ref.read(voiceProvider).prepare(g.coming(most: 3));
    }
    if (n.tooFast && !_tooFast && _get(tooFastSetting)) Knock.long();
    _tooFast = n.tooFast;
    if (!n.guessed && !n.offWay && (_metres.isEmpty || n.gone > _metres.last + 15)) {
      _metres.add(n.gone);
      _when.add(when);
    }
    if (n.offWay) _newWay(n);
    if (n.arrived && !(before?.arrived ?? false)) _arrived();
    _keep();
    _tell(n);
  }

  void _knock(YfKnock? k) {
    switch (k) {
      case YfKnock.left:
        Knock.left();
      case YfKnock.right:
        Knock.right();
      case YfKnock.long:
        Knock.long();
      case null:
        break;
    }
  }

  // Another way.

  Future<void> _newWay(YfNow n) async {
    final v = state, g = _guide, h = ref.read(meProvider).here;
    if (v == null || g == null || h == null || v.looking || Clock.unix - _again < 3) return;
    _again = Clock.unix;
    state = v.copy(looking: true);
    try {
      final way = await _find(v, h, n);
      if (g != _guide || state == null) return;
      _learn(v.way);
      _take(g, way, v.going, stops: v.stopsLeft);
    } on AppFailure catch (e) {
      // The old way stays, and the next position asks again.
      if (g == _guide) state = state?.copy(looking: false, failure: () => e);
    } on Object catch (e) {
      Log.warn('guide', e);
      if (g == _guide) state = state?.copy(looking: false);
    }
  }

  Future<Way> _find(GuideView v, Here h, YfNow n) async {
    final roads = (await ref.read(engineProvider.future)).roads;
    AppFailure? why;
    if (roads != null && v.way.from.isEmpty) {
      try {
        return Way(await roads.again(at: h.at, heading: h.heading, old: v.way.core, gone: n.gone, stop: YfStop()));
      } on YfError catch (e) {
        why = AppFailure.of(e);
      }
    }
    final l = await ref
        .read(wayFinderProvider)
        .far(_ask(v, h, [for (final s in v.stopsLeft) s.at, v.going.to.at]), why);
    return l.first;
  }

  WayAsk _ask(GuideView v, Here h, List<Point> to) => WayAsk(
    stops: [h.at, ...to],
    by: v.way.about.by,
    wish: v.way.about.wish,
    heading: h.heading < 0 ? null : h.heading,
    most: 1,
    avoid: v.going.avoid,
    blocked: readAreas(_get(keptAreas)),
  );

  void _take(YfGuide g, Way way, Going going, {required List<Spot> stops, Spot? to, Spot? then}) {
    g.newWay(way: way.core);
    ref.read(aheadProvider).along(way.line);
    _metres.clear();
    _when.clear();
    final v = state!;
    state = v.copy(
      way: way,
      going: Going(
        way: way,
        to: to ?? going.to,
        stops: stops,
        avoid: going.avoid,
        home: going.home,
        then: then ?? going.then,
      ),
      looking: false,
      failure: () => null,
      version: v.version + 1,
    );
    unawaited(_landmarks());
    unawaited(_keepAll());
    unawaited(_traffic());
  }

  /// Drives by a place first.
  Future<void> goBy(Spot stop) async => _go([stop, ...?state?.stopsLeft]);

  /// Parks at [park] and walks the rest.
  Future<void> parkAt(Spot park) async => _go(const [], to: park, then: state?.going.then ?? state?.going.to);

  /// Leaves the next stop out.
  Future<void> skipStop() async => _go([...?state?.stopsLeft.skip(1)]);

  Future<void> _go(List<Spot> stops, {Spot? to, Spot? then}) async {
    final v = state, g = _guide;
    if (v == null || g == null) return;
    final from = ref.read(meProvider).here ?? Here(v.way.line.first, when: _seconds), target = to ?? v.going.to;
    state = v.copy(looking: true);
    try {
      final ask = _ask(v, from, [for (final s in stops) s.at, target.at]);
      final l = await ref.read(wayFinderProvider).find(ask, YfStop());
      if (g != _guide || state == null) return;
      _learn(v.way);
      _take(g, l.first, v.going, stops: stops, to: target, then: then);
    } on AppFailure catch (e) {
      if (g == _guide) state = state?.copy(looking: false, failure: () => e);
    } on Object catch (e) {
      Log.warn('guide', e);
      if (g == _guide) state = state?.copy(looking: false);
    }
  }

  // The end.

  void _arrived() {
    final v = state!;
    ref.read(meProvider.notifier).done(this);
    ref.read(aheadProvider).along(const []);
    _clock?.cancel();
    _learn(v.way);
    if (v.way.about.by.motor && _get(noticeParked)) {
      ref.read(parkedProvider.notifier).here(ref.read(meProvider).at ?? v.going.to.at, byItself: true);
    }
    unawaited(Running.off(this));
    if (_get(watchSetting)) unawaited(Tell.cancel(TellId.turn));
    _forgetFiles();
  }

  /// How long the streets really took, for the next times.
  void _learn(Way way) {
    if (_metres.length < 4 || way.from.isNotEmpty) return;
    final metres = [..._metres], when = [..._when], by = way.about.by, at = _when.first.round();
    way.core
        .learnt(metres: metres, when: when)
        .then((l) => ref.read(learnProvider).learnStreets(by, at, l))
        .catchError((Object e) => Log.warn('guide', e));
  }

  Future<void> stop() async {
    final v = state;
    if (v != null && !v.arrived) _learn(v.way);
    await _end();
    state = null;
  }

  Future<void> _end({bool keepFiles = false}) async {
    _run++;
    ref.read(stepLearnerProvider).stop();
    _guide = null;
    _clock?.cancel();
    _track.clear();
    _metres.clear();
    _when.clear();
    _heard = 0;
    _told = '';
    ref.read(meProvider.notifier).done(this);
    ref.read(aheadProvider).along(const []);
    unawaited(ref.read(voiceProvider).stop());
    await Running.off(this);
    if (_get(watchSetting)) await Tell.cancel(TellId.turn);
    if (!keepFiles) _forgetFiles();
  }

  /// Seconds until the next turn has to be said, for stories that want to be told in between.
  double get room {
    final v = state, n = v?.now;
    if (v == null || _guide == null) return double.infinity;
    if (n == null || n.offWay) return 0;
    final speed = v.way.about.by.motor ? 12.0 : 1.5;
    return (n.turn.metres - (v.way.about.by.motor ? 400 : 45)) / speed;
  }

  /// The last sentence once more, or the turn that comes next.
  void sayAgain() {
    final n = state?.now;
    if (n != null) ref.read(voiceProvider).words(n.turn.text);
  }

  // After the app was closed.

  Future<void> _keepAll() async {
    final v = state, g = _guide;
    if (v == null || g == null) return;
    try {
      await Folder.write(_wayFile, await v.way.core.save());
      await Folder.write(
        _file,
        utf8.encode(
          jsonEncode({
            'to': v.going.to.toJson(),
            'stops': [for (final s in v.going.stops) s.toJson()],
            'avoid': v.going.avoid.toList(),
            'home': v.going.home,
            if (v.going.then != null) 'then': v.going.then!.toJson(),
            'from': v.way.from,
            'since': v.since,
          }),
        ),
      );
      _saved = 0;
      _keep();
    } on Object catch (e) {
      Log.warn('guide', e);
    }
  }

  void _keep() {
    if (Clock.unix - _saved < 4 || _guide == null) return;
    _saved = Clock.unix;
    unawaited(Folder.write(_stateFile, utf8.encode(_guide!.state())).catchError((Object e) => Log.warn('guide', e)));
  }

  /// All three at once and without waiting: what the next guidance writes comes after it.
  static void _forgetFiles() {
    for (final f in [_file, _wayFile, _stateFile]) {
      Folder.remove(f).ignore();
    }
  }

  /// Goes on with a guidance that was running when the app was closed or killed, not more than an hour ago.
  Future<bool> goOn() async {
    if (state != null || !_file.existsSync() || !_wayFile.existsSync() || !_stateFile.existsSync()) return false;
    try {
      if (Clock.now().difference(_stateFile.lastModifiedSync()).inMinutes > 60) {
        _forgetFiles();
        return false;
      }
      final j = jsonDecode(await _file.readAsString()) as Map;
      Spot spot(Object? x) => Spot.fromJson((x! as Map).cast());
      final way = Way(await YfWay.load(bytes: await _wayFile.readAsBytes()), from: j['from'] as String? ?? '');
      final guide = await YfGuide.resume(way: way.core, words: await _talk(), state: await _stateFile.readAsString());
      guide.set_(ways: _ways());
      state = GuideView(
        going: Going(
          way: way,
          to: spot(j['to']),
          stops: [for (final s in j['stops'] as List) spot(s)],
          avoid: {...(j['avoid'] as List).cast<String>()},
          home: j['home'] == true,
          then: j['then'] == null ? null : spot(j['then']),
        ),
        way: way,
        since: j['since'] as int? ?? Clock.unix,
      );
      ref.read(meProvider.notifier).need(this, Need.guide);
      _begin(guide);
      return true;
    } on Object catch (e) {
      Log.warn('guide', e);
      _forgetFiles();
      return false;
    }
  }

  // The line of the system: Android keeps an app with it alive, and it stands on the lock screen and on a watch.

  Future<void> _foreground() => Running.on(
    this,
    title: w('On the way to {place}', {'place': state?.going.to.title ?? ''}),
    text: w('yfgo tells you each turn'),
  );

  String _left(YfNow n) {
    final m = ref.read(amountsProvider);
    return w('There at {time}, {way} left', {'time': m.hour(state?.arrive ?? 0), 'way': m.way(n.left)});
  }

  Future<void> _tell(YfNow n) async {
    final m = ref.read(amountsProvider);
    final title = '${m.way(n.turn.metres)}, ${n.turn.text}';
    if (title == _told) return;
    _told = title;
    await Running.say(this, title: title, text: _left(n));
  }

  // Jams, with the person's own key.

  Future<void> _traffic() async {
    final v = state;
    if (v == null || v.arrived || !v.way.about.by.motor) return;
    final traffic = ref.read(trafficProvider);
    if (!traffic.known) return;
    final gone = v.now?.gone ?? 0;
    final version = v.version;
    final d = await traffic.delay(v.way, from: gone);
    if (d != null && state?.version == version) state = state?.copy(jam: math.max(0, d));
  }
}

extension Motor on YfBy {
  bool get motor => this == YfBy.car || this == YfBy.motorbike;
}

/// Knocks also in a car or on a motorbike. On foot and by bicycle they always come.
const knockSetting = Setting('guide.knock', false);

/// Each turn as a notice of its own, which a watch shows, and the lock screen of an iPhone.
const watchSetting = Setting('guide.watch', false);
