import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/area.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/line.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import 'download.dart';
import 'far.dart';
import 'maker.dart';
import 'online.dart';
import 'regions.dart';

/// yfgo may load the area around you by itself when the map comes too slowly from the internet.
const autoArea = Setting('offline.auto', true);

/// When you were last inside each area that yfgo loaded by itself: id and Unix seconds.
const _seen = Setting<Map<String, Object?>>('offline.auto.seen', {});

/// The rule: only when streaming is slow, only where you really are, only without cost, and only where nothing is saved.
/// The area is a circle of up to 25 km. Where a city is so dense that it would be large, the circle is smaller.
bool wantsArea({
  required bool on,
  required bool slow,
  required bool mayLoad,
  required Here? here,
  required NoHere no,
  required bool covered,
}) => on && slow && mayLoad && no == NoHere.none && here != null && !here.rough && !here.old && !covered;

/// Bytes that yfgo takes by itself at most, for the map of the area.
const autoMost = 90 * 1000 * 1000;

/// An area that yfgo loaded and where you have not been for so long goes when a new one is there.
const autoStays = 14 * 86400;

final autoProvider = Provider<Auto>((ref) {
  final a = Auto(ref);
  ref.onDispose(a.close);
  return a;
});

class Auto {
  Auto(this._ref) {
    _pieces.slow.addListener(look);
    _ref.listen(mayLoadProvider, (_, _) => look());
    _ref.listen(
      meProvider.select((m) => (m.no, m.at == null ? null : ((m.at!.$1 * 50).round(), (m.at!.$2 * 50).round()))),
      (_, _) => look(),
    );
    _ref.listen(regionsProvider, (_, _) => _tidy());
    _ref.listen(setting(autoArea), (_, on) => on ? look() : _off());
    Future.microtask(look);
  }
  final Ref _ref;
  bool _busy = false, _gone = false;

  OnlinePieces get _pieces => _ref.read(onlinePiecesProvider);
  List<Region> get _regions => _ref.read(regionsProvider);

  bool _covers(Region r, Point at) {
    try {
      return YfShape.fromJson(text: r.shape).has(lon: at.$1, lat: at.$2);
    } on Object {
      return false;
    }
  }

  Future<void> look() async {
    if (_busy || _gone) return;
    final me = _ref.read(meProvider), here = me.here;
    if (here != null && me.no == NoHere.none) _visit(here.at);
    final d = _ref.read(downloadsProvider);
    final on = _ref.read(settingsProvider.notifier).get(autoArea);
    if (!wantsArea(
      on: on,
      slow: _pieces.slow.value,
      mayLoad: _ref.read(mayLoadProvider),
      here: here,
      no: me.no,
      covered:
          here != null &&
          (_regions.any((r) => r.parts.containsKey(Part.map) && _covers(r, here.at)) ||
              d.any((l) => _over(l.wish, here.at))),
    )) {
      return;
    }
    _busy = true;
    try {
      await _load(here!.at);
    } on Object catch (e) {
      Log.say('auto', AppFailure.of(e).code);
    } finally {
      _busy = false;
    }
  }

  bool _over(Wish w, Point at) {
    try {
      return YfShape.fromJson(text: w.shape).has(lon: at.$1, lat: at.$2);
    } on Object {
      return false;
    }
  }

  Future<void> _load(Point at) async {
    // To about a kilometre: the shape says enough about where somebody lives.
    final middle = ((at.$1 * 100).round() / 100, (at.$2 * 100).round() / 100);
    final planet = await _ref.sure(farPlanetProvider.future);
    late YfShape shape;
    for (final km in const [25, 18, 12, 8]) {
      shape = YfShape.circle(lon: middle.$1, lat: middle.$2, metres: km * 1000);
      if (await mapBytes(planet, shape, 15) <= autoMost) break;
    }
    if (_gone) return;
    final id = 'auto${Clock.unix.toRadixString(36)}';
    await _ref
        .read(downloadsProvider.notifier)
        .start(
          Wish(
            id: id,
            name: w('Around you'),
            shape: shape.toJson(),
            parts: const {Part.map, Part.places, Part.routes},
            root: Folder.folder('regions'),
            auto: true,
            languages: {Words.language, 'en'}.toList(),
          ),
        );
  }

  void _visit(Point at) {
    final s = _ref.read(settingsProvider.notifier), was = s.get(_seen);
    final now = {...was};
    for (final r in _regions) {
      if (r.auto && _covers(r, at) && Clock.unix - ((was[r.id] as num?) ?? 0) > 3600) now[r.id] = Clock.unix;
    }
    if (jsonEncode(now) != jsonEncode(was)) s.put(_seen, now);
  }

  /// A new area around you is whole: the one where you lived before goes, when you have not been there for two weeks.
  Future<void> _tidy() async {
    final l = _regions.where((r) => r.auto && r.parts.containsKey(Part.map)).toList();
    if (l.length < 2 || _busy) return;
    final seen = _ref.read(settingsProvider.notifier).get(_seen);
    final here = _ref.read(meProvider).at;
    for (final r in l) {
      if (here != null && _covers(r, here)) continue;
      if (Clock.unix - ((seen[r.id] as num?) ?? r.made) < autoStays) continue;
      await _ref.read(downloadsProvider.notifier).remove(r);
      return;
    }
  }

  /// Switched off: what is on its way ends. What is there stays until the person removes it.
  Future<void> _off() async {
    for (final l in _ref.read(downloadsProvider)) {
      if (l.wish.auto) await _ref.read(downloadsProvider.notifier).cancel(l.wish.id);
    }
  }

  void close() => _gone = true;
}
