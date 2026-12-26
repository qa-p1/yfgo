import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/yf_map.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import 'along.dart';
import 'links.dart';
import 'online.dart';

/// Also asks Photon when the device knows little about the place that is searched.
const searchOnline = Setting('search.online', true);

/// One search with everything it found. The page listens to it. What was found on the device comes first, and what comes later
/// from the internet is put below, so nothing that is seen moves.
class Finder extends ChangeNotifier {
  Finder(this.box, {this.pick = false}) {
    // Places that arrive while somebody searches belong to the answer: it is made again with them.
    _engine = box.listen<AsyncValue<Engine>>(engineProvider, (was, now) {
      if (now.value == null || identical(was?.value, now.value) || was?.value == null || _looking) return;
      if (!empty && along == null && linked == null && !_gone) unawaited(again().catchError((_) {}));
    });
  }
  late final ProviderSubscription<Object?> _engine;

  final ProviderContainer box;

  /// The person chooses a place for another page: no tools and settings among the results.
  final bool pick;

  String words = '';
  YfAnswer? answer;

  /// From the internet, those that are not in [answer] already: the near ones first. What is in another part of the world is
  /// shown only when nothing here has these words and nothing here is still coming.
  List<Spot> get online {
    if (_net.isEmpty) return _net;
    final at = from;
    if (at == null) return _net;
    double far(Spot s) => metresBetween(at, s.at);
    final here = _net.where((s) => far(s) <= farFrom).toList()..sort((a, b) => far(a).compareTo(far(b)));
    final fits = here.isNotEmpty || (answer?.near.any((h) => h.why.words >= 0.75) ?? false);
    final there = _net.where((s) => far(s) > farFrom);
    return [...here, if (!fits && !coming) ...there else if (answer?.lead == null) ...there.where(_says).take(2)];
  }

  /// Whether a place far away has all of the words in its name and town, and not only some: "Gateway of India Mumbai".
  bool _says(Spot s) {
    List<String> parts(String t) => t.toLowerCase().split(RegExp(r'[\s,.\-]+')).where((x) => x.isNotEmpty).toList();
    final asked = parts(words), name = parts(s.title), all = {...name, ...parts(s.area)};
    return asked.length > 1 && asked.every(all.contains) && asked.where(name.contains).length * 2 > name.length;
  }

  List<Spot> _net = const [];

  /// What the internet said to the same words a moment ago: places that arrive make the answer anew, and ask nobody twice.
  (String, List<Spot>)? _said;

  /// What is further away is somewhere else, in metres. The core has the same.
  static const farFrom = 150000.0;

  /// `asking`, `failed`, `offline` or empty.
  String onlineState = '';

  /// On the way: the minutes that each place adds, by its number.
  List<AlongHit>? along;

  /// `home` when a way home is asked for and nobody said where that is.
  String missing = '';
  AppFailure? failure;

  /// "12 Janpath", of which only the street is known.
  bool withoutNumber = false;
  bool busy = false;
  int took = 0;
  YfFilter only = const YfFilter(flags: [], open: false, kinds: []);
  final Set<String> without = {};

  /// The box of the map that is searched. It changes only when the person says "Search this area" or types after moving the map.
  late (double, double, double, double) view = box.read(mapProvider).seen;

  /// The map alone decides where to rank from, not the person. After "Search this area".
  bool here = false;

  /// Places around are being loaded, so what is not found yet may still come.
  bool get coming => _loads > 0;
  int _loads = 0;

  /// The places around here are not known, because they could not be loaded. So "nothing found" would not be true.
  bool unreached = false;

  /// Where nothing is saved, the places around are loaded from the world files as soon as somebody wants to search: around the
  /// person, and where the map is, because that is what they look at. What arrives makes the answer anew by itself.
  Future<void> bringAround() async {
    // Not while pages are built: the map cannot say then what is seen.
    await null;
    if (_gone) return;
    final me = box.read(meProvider).at, wide = (view.$3 - view.$1).abs();
    final middle = ((view.$1 + view.$3) / 2, (view.$2 + view.$4) / 2);
    final to = [if (!here) ?me, if (wide < 0.7 || me == null && wide < 3) middle];
    if (to.isEmpty) return;
    _loads++;
    unreached = false;
    _tell();
    try {
      final areas = box.read(areaOnlineProvider);
      final l = await Future.wait([for (final p in to) areas.index(p).then((i) => i != null || areas.isBare(p))]);
      unreached = l.contains(false);
    } finally {
      _loads--;
      _tell();
    }
  }

  bool _looking = false;

  /// The places of another town are on their way, because the words name it.
  bool get looking => _looking;
  String _looked = '';

  /// "Charminar Hyderabad": the places of that town are not here, so they are loaded, its middle first, until it is found.
  Future<void> _lookThere(Point at) async {
    final s = box.read(settingsProvider.notifier), text = words;
    if (_looking || _looked == text || s.get(onlyOffline) || !s.get(searchOnline)) return;
    _looking = true;
    _looked = text;
    _loads++;
    _tell();
    try {
      final areas = box.read(areaOnlineProvider);
      for (final (part, whole) in const [
        ([(0.0, 0.0)], false),
        ([(0.0, 0.0)], true),
        ([(-0.12, -0.12), (0.12, -0.12), (-0.12, 0.12), (0.12, 0.12)], true),
      ]) {
        await Future.wait([for (final (x, y) in part) areas.index((at.$1 + x, at.$2 + y), whole: whole)]);
        if (_gone || words != text) return;
        await _find(entered: true);
        if (_gone || words != text || answer?.look == null) return;
      }
    } finally {
      _looking = false;
      _loads--;
      // What was typed meanwhile may have another town in it.
      if (!_gone && words != text) unawaited(again().catchError((_) {}));
      _tell();
    }
  }

  final _run = Latest(), _wayRun = Latest();
  Timer? _wait, _pause;
  Completer<void>? _online;
  int _turn = 0;
  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    _engine.close();
    _run.stop();
    _wayRun.stop();
    _wait?.cancel();
    _pause?.cancel();
    _hush();
    super.dispose();
  }

  void _tell() => _gone ? null : notifyListeners();
  void _hush() {
    if (!(_online?.isCompleted ?? true)) _online!.complete();
    _online = null;
  }

  bool get empty => words.trim().isEmpty && only.kinds.isEmpty && only.shape == null;
  bool get filtered => only.open || only.flags.isNotEmpty;

  /// Everything found nearby, for the map.
  List<YfPlace> get places => [
    if (along != null) ...along!.map((a) => a.place) else ...?answer?.near.map((h) => h.place),
  ];

  /// From where the distances are.
  Point? get from => answer == null ? null : (answer!.fromLon, answer!.fromLat);

  Future<void> type(String to, {bool entered = false}) async {
    if (to != words) without.clear();
    words = to;
    await _find(entered: entered);
  }

  Future<void> again() => _find(entered: true);

  Future<void> filter({List<String>? flags, bool? open, List<String>? kinds, String? shape}) {
    only = YfFilter(
      flags: flags ?? only.flags,
      open: open ?? only.open,
      kinds: kinds ?? only.kinds,
      shape: shape ?? only.shape,
    );
    return _find(entered: true);
  }

  /// Takes away one thing that was understood.
  Future<void> drop(String chip) {
    without.add(chip);
    return _find(entered: true);
  }

  Future<void> searchHere() {
    view = box.read(mapProvider).seen;
    here = true;
    unawaited(bringAround().catchError((_) {}));
    return _find(entered: true);
  }

  YfAsk askFor(String text, {Point? around}) {
    final me = box.read(meProvider).at;
    final view = around == null ? this.view : (around.$1 - 0.05, around.$2 - 0.05, around.$1 + 0.05, around.$2 + 0.05);
    return YfAsk(
      words: text,
      me: here ? null : me,
      view: YfBounds(west: view.$1, south: view.$2, east: view.$3, north: view.$4),
      when: Clock.unix,
      language: Words.language,
      yours: box.read(yoursForSearch),
      only: only,
      without: without.toList(),
      pages: pick
          ? const []
          : [
              for (final (i, e) in box.read(entriesProvider).indexed)
                ('$i', '${e.title}, ${w(e.title)}, ${e.words.replaceAll(' ', ', ')}'),
            ],
      limit: 400,
      most: 24,
    );
  }

  Future<void> _find({required bool entered}) async {
    final turn = ++_turn;
    _wait?.cancel();
    _wayRun.stop();
    _hush();
    if (empty) {
      _run.stop();
      answer = null;
      _net = const [];
      onlineState = missing = '';
      along = null;
      failure = null;
      busy = withoutNumber = false;
      return _tell();
    }
    busy = true;
    if (entered) _tell();
    final clock = Stopwatch()..start();
    try {
      final index = (await box.read(engineProvider.future)).index;
      var text = words.trim(), bare = false;
      YfAnswer? a;
      if (index != null) {
        a = await _run((stop) => index.find(ask: askFor(text), stop: stop));
        if (turn != _turn) return;
        final street = _noNumber(text);
        if (a != null && _nothing(a) && street != null) {
          final b = await _run((stop) => index.find(ask: askFor(street), stop: stop));
          if (turn != _turn) return;
          final streets = b.near.where((h) => h.place.kind == 'street').toList();
          if (streets.isNotEmpty) {
            bare = true;
            a = b;
          }
        }
      }
      // The map lies in another town, and nothing there has this name: then what is around the person.
      final me = box.read(meProvider).at;
      if (index != null && a != null && _nothing(a) && a.look == null && !here && me != null) {
        if (metresBetween((a.fromLon, a.fromLat), me) > 5000) {
          final b = await _run(
            (stop) => index.find(
              ask: askFor(text, around: me),
              stop: stop,
            ),
          );
          if (turn != _turn) return;
          if (!_nothing(b)) a = b;
        }
      }
      answer = a;
      withoutNumber = bare;
      took = clock.elapsedMilliseconds;
      failure = null;
      missing = '';
      along = null;
      _net = const [];
      onlineState = '';
      busy = false;
      _tell();
      if (a?.link case final link?) return await _open(link, turn);
      if (a != null && a.understood.any((c) => c.what == 'along')) return await _along(a, turn);
      _later(turn, entered);
      if (a?.look case final at? when !_looking) {
        // Not at every letter: "paris" is typed on the way to "parisian".
        _pause?.cancel();
        _pause = Timer(Duration(milliseconds: entered ? 0 : 600), () {
          if (turn == _turn) _lookThere(at).catchError((Object e) => Log.warn('search', e));
        });
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || turn != _turn) return;
      failure = e;
      busy = false;
      _tell();
    }
  }

  static bool _nothing(YfAnswer a) =>
      a.near.isEmpty && a.lead == null && a.far.isEmpty && a.kinds.isEmpty && a.action.isEmpty && a.link == null;

  /// "12 Janpath" and "Janpath 12" without the number, null when there is none.
  static String? _noNumber(String s) {
    final t = s
        .replaceFirst(RegExp(r'^\d+[a-zA-Z]?(?:[-/]\d+[a-zA-Z]?)?,?\s+'), '')
        .replaceFirst(RegExp(r',?\s+\d+[a-zA-Z]?(?:[-/]\d+[a-zA-Z]?)?$'), '');
    return t == s || t.length < 3 ? null : t;
  }

  // Later, below.

  /// Whether the internet can add something: this part of the world is not saved, or hardly anything was found.
  Future<bool> _wantsOnline(YfAnswer? a) async {
    if (words.trim().length < 3 || only.kinds.isNotEmpty || only.shape != null) return false;
    final s = box.read(settingsProvider.notifier);
    if (!s.get(searchOnline)) return false;
    if (a != null && (a.understood.isNotEmpty || a.action.isNotEmpty || a.pages.isNotEmpty)) return false;
    if (a == null) return true;
    final e = await box.read(engineProvider.future);
    if (!e.covers((a.fromLon, a.fromLat)) || a.near.where((h) => h.why.words > 0.75).length < 2) return true;
    // Several words, and nothing that anybody knows has them here: it may be the name of something far away.
    return words.trim().contains(' ') && a.lead == null && !a.near.any((h) => h.why.words > 0.75 && h.why.known >= 0.3);
  }

  void _later(int turn, bool entered) {
    _wait = Timer(const Duration(milliseconds: 400), () async {
      if (!await _wantsOnline(answer) || turn != _turn) return;
      if (box.read(settingsProvider.notifier).get(onlyOffline)) {
        onlineState = 'offline';
        return _tell();
      }
      final near = from ?? box.read(meProvider).at ?? ((view.$1 + view.$3) / 2, (view.$2 + view.$4) / 2);
      final gone = _online = Completer<void>();
      final o = OnlineSearch(box.read(clientProvider));
      onlineState = 'asking';
      _tell();
      try {
        final asked = '${words.trim()} ${rounded(near.$1, near.$2)}';
        var l = _said?.$1 == asked ? _said!.$2 : const <Spot>[];
        if (l.isEmpty) {
          try {
            l = await o.photon(words.trim(), near, Words.language, gone.future);
          } on Object catch (x) {
            final e = AppFailure.of(x);
            if (!entered || e.stopped || e is OnlyOffline || turn != _turn) rethrow;
          }
          if (l.isEmpty && entered && turn == _turn) l = await o.nominatim(words.trim(), near, Words.language);
          if (turn != _turn) return;
          _said = (asked, l);
        }
        final known = [
          for (final p in [...places, ?answer?.lead?.place]) Spot.of(p),
        ];
        _net = [
          for (final s in l)
            if (!known.any((k) => k.same(s) || (k.title == s.title && metresBetween(k.at, s.at) < 300))) s,
        ];
        onlineState = '';
      } on Object catch (x) {
        final e = AppFailure.of(x);
        if (turn != _turn || e.stopped) return;
        onlineState = e is OnlyOffline ? 'offline' : 'failed';
      }
      _tell();
    });
  }

  Future<void> _open(String link, int turn) async {
    busy = true;
    _tell();
    try {
      final to = await openShortLink(box.read(clientProvider), link);
      if (turn != _turn) return;
      busy = false;
      if (to == null) {
        failure = AppFailure('link', w('This link does not say where it leads.'));
      } else if (to.at != null) {
        linked = Spot(at: to.at!, name: to.text, source: 'link');
      } else if (to.what == 'words') {
        return await type(to.text, entered: true);
      } else {
        failure = AppFailure('link', w('This link does not say where it leads.'));
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (turn != _turn) return;
      busy = false;
      failure = e is OnlyOffline
          ? AppFailure('only-offline', w('A short link must be opened once, and "Only offline" is on.'))
          : e;
    }
    _tell();
  }

  /// Where a short link led.
  Spot? linked;

  Future<void> _along(YfAnswer a, int turn) async {
    final what = a.understood.firstWhere((c) => c.what == 'along').text;
    var to = a.target;
    if (to == null && (what == 'home' || what == 'work')) to = box.read(roleProvider(what))?.spot.at;
    final me = box.read(meProvider).at;
    if (to == null || me == null) {
      missing = to == null ? what : 'me';
      return _tell();
    }
    busy = true;
    _tell();
    try {
      final e = await box.read(engineProvider.future);
      final chips = a.understood;
      final l = await _wayRun(
        (stop) => alongTrip(
          e,
          from: me,
          to: to!,
          only: YfFilter(
            flags: {
              ...only.flags,
              for (final c in chips)
                if (c.what == 'flag') c.text,
            }.toList(),
            open: only.open || chips.any((c) => c.what == 'open'),
            kinds: {
              ...only.kinds,
              for (final c in chips)
                if (c.what == 'kind') ?kindTitled(c.text),
            }.toList(),
          ),
          stop: stop,
        ),
      );
      if (turn != _turn) return;
      along = l;
      busy = false;
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || turn != _turn) return;
      busy = false;
      failure = e;
    }
    _tell();
  }

  /// All branches of a chain, the nearest first.
  Future<List<YfNear>> branches(YfHit h) async {
    final index = (await box.read(engineProvider.future)).index;
    if (index == null) return const [];
    try {
      final at = box.read(meProvider).at ?? from ?? (h.place.lon, h.place.lat);
      return [
        for (final p in await index.places(ids: Int64List.fromList([h.place.id, ...h.more.inner])))
          YfNear(place: p, metres: metresBetween(at, (p.lon, p.lat))),
      ]..sort((a, b) => a.metres.compareTo(b.metres));
    } on Object catch (e) {
      Log.warn('search', e);
      return const [];
    }
  }

  /// "93 within 1.5 km", kept while the page is open.
  final Map<String, Future<int>> _counts = {};
  Future<int> count(String kind) {
    final at = from ?? (0, 0);
    return _counts['$kind $at'] ??= () async {
      try {
        final index = (await box.read(engineProvider.future)).index;
        final l = await index?.near(
          lon: at.$1,
          lat: at.$2,
          only: YfFilter(flags: const [], open: false, kinds: [kind]),
          within: 1500,
          most: 100,
          when: Clock.unix,
        );
        return l?.length ?? 0;
      } on Object {
        return 0;
      }
    }();
  }
}

/// The id of a kind by its title in the language of the app, as a chip has it.
String? kindTitled(String title) =>
    yfKinds(language: Words.language)
        .where((k) => k.title.toLowerCase() == title.toLowerCase())
        .map((k) => k.id)
        .firstOrNull;

/// The parts of the score in plain words, one line: why a result is there.
String whyWords(YfHit h, String typed) {
  final y = h.why;
  final l = <String>[
    if (y.words >= 0.99)
      w('it has exactly this name')
    else if (y.words >= 0.9)
      w('its name starts with what you typed')
    else if (y.words >= 0.78)
      w('a word of its name fits')
    else if (y.words > 0)
      w('its name is like what you typed'),
    if (y.near > 0.7) w('it is close') else if (y.near > 0.3) w('it is not far for its kind'),
    if (y.known > 0.6) w('many people know it') else if (y.known > 0.35) w('it is quite known'),
    if (y.you > 0.05) w('you were interested in it before'),
    if (y.now > 0.7) w('it fits this hour'),
  ];
  if (l.isEmpty) return w('It is one of the nearest of its kind.');
  final all = l.length == 1 ? l.single : w('{a} and {b}', {'a': l.sublist(0, l.length - 1).join(', '), 'b': l.last});
  return w('It is here because {why}.', {'why': all});
}

/// The first code that a text has, for pages that only need a point.
Point? pointIn(String text, Point near) {
  final l = yfReadLink(text: text);
  return l?.at ?? yfReadCode(text: text, nearLon: near.$1, nearLat: near.$2);
}
