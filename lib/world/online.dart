import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/tiles.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/net/line.dart';
import '../core/point.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/tiles.dart';
import '../map/yf_map.dart';
import 'far.dart';
import 'pieces.dart';
import 'regions.dart';
import 'tile_at.dart';

/// Where a piece from far can come from.
abstract class PieceSource {
  /// For the log and for "How the map comes".
  String get name;

  /// Whether "there is nothing there" may be believed.
  bool get sure;

  /// Null: there is nothing there.
  Future<Uint8List?> piece(int z, int x, int y, Future<void> cancelled);
}

/// Our own world files, piece by piece.
class OwnPieces implements PieceSource {
  OwnPieces(this.planet);
  final Future<FarPlanet> Function() planet;
  @override
  String get name => 'yfgo';
  @override
  bool get sure => true;
  @override
  Future<Uint8List?> piece(int z, int x, int y, Future<void> cancelled) async =>
      (await planet()).piece(z, x, y, cancelled: cancelled);
}

/// OpenFreeMap: the whole world for everybody, in another kind of pieces that the core turns into ours.
class OpenPieces implements PieceSource {
  OpenPieces(this.client);
  final YfClient client;
  static final about = Uri.parse('https://tiles.openfreemap.org/planet');

  Future<String>? _address;

  /// Pieces that were just loaded: of one of zoom 14 four of ours are cut.
  final Map<(int, int, int), _Sheet> _last = {};

  @override
  String get name => 'OpenFreeMap';

  /// An empty piece may also mean that this week's map was put away on the server.
  @override
  bool get sure => false;

  static File get _kept => Folder.file('world/open');
  bool _renewed = false;

  /// An address that leads nowhere any more.
  String? _bad;

  /// Where the pieces lie. The address changes about once a week, so the one from last time is good to begin with, and the newest
  /// is asked for behind it.
  Future<String> _where() => _address ??=
      () async {
        try {
          if (await _kept.exists()) {
            final old = await _kept.readAsString();
            if (old != _bad && old.startsWith('https://') && old.contains('{z}')) {
              unawaited(_renew().then((_) {}, onError: (_) {}));
              return old;
            }
          }
        } on Object catch (e) {
          Log.warn('pieces', e);
        }
        return _ask();
      }().catchError((Object e) {
        _address = null; // asked again the next time
        throw e;
      });

  Future<void> _renew() async {
    if (_renewed) return;
    _renewed = true;
    try {
      _address = Future.value(await _ask());
    } on Object {
      _renewed = false;
      rethrow;
    }
  }

  Future<String> _ask() async {
    final a = await client.get(about, why: Why.map, keep: _bad == null ? const Duration(days: 1) : Duration.zero);
    final l = a.status == 200 ? ((a.json! as Map)['tiles'] as List?) : null;
    if (l == null || l.isEmpty) throw AppFailure('far', w('The map cannot be reached now.'));
    final at = '${l.first}';
    unawaited(Folder.write(_kept, utf8.encode(at)).catchError((Object e) => Log.warn('pieces', e)));
    return at;
  }

  @override
  Future<Uint8List?> piece(int z, int x, int y, Future<void> cancelled) async {
    final n = yfOmtFrom(z: z, x: x, y: y), k = (n.z, n.x, n.y);
    final f = _last.remove(k) ?? _Sheet((stop) => _load(n, stop));
    _last[k] = f; // at the end: the newest
    if (_last.length > 12) _last.remove(_last.keys.first);
    f.wanted++;
    cancelled.then((_) {
      if (--f.wanted > 0 || f.here || f.stop.isCompleted) return;
      f.stop.complete();
      if (identical(_last[k], f)) _last.remove(k);
    });
    final Uint8List b;
    try {
      b = await f.bytes;
    } on Object {
      if (identical(_last[k], f)) _last.remove(k);
      rethrow;
    }
    return b.isEmpty ? null : yfOmt(bytes: b, z: z, x: x, y: y);
  }

  Future<Uint8List> _load(YfPieceName n, Future<void> cancelled) async {
    final where = await _where();
    final at = where.replaceFirst('{z}', '${n.z}').replaceFirst('{x}', '${n.x}').replaceFirst('{y}', '${n.y}');
    final a = await client.get(Uri.parse(at), why: Why.map, cancelled: cancelled, finish: true);
    if (a.status == 200) return a.bytes;
    if (a.status == 204) return Uint8List(0);
    if (a.status == 404 && _bad != where) {
      // The map of last week is gone.
      _bad = where;
      _address = null;
    }
    throw AppFailure('far', w('The map cannot be reached now.'));
  }
}

/// A piece of OpenFreeMap on its way, for all of ours that are in it. It is given up when nobody wants any of them.
class _Sheet {
  _Sheet(Future<Uint8List> Function(Future<void> stop) load) {
    bytes = load(stop.future).then((b) {
      here = true;
      return b;
    });
    bytes.ignore();
  }
  final stop = Completer<void>();
  late final Future<Uint8List> bytes;
  int wanted = 0;
  bool here = false;
}

/// How quickly a source has answered.
class Pace {
  final List<int> _last = [];
  final List<bool> _good = [];

  void took(int ms) {
    _last.add(ms);
    if (_last.length > 20) _last.removeAt(0);
    _note(true);
  }

  void failed() => _note(false);
  void _note(bool ok) {
    _good.add(ok);
    if (_good.length > 12) _good.removeAt(0);
  }

  int get count => _last.length;

  /// The middle of the last 20 times in milliseconds, null until there are four.
  int? get median => _last.length < 4 ? null : (([..._last]..sort())[_last.length ~/ 2]);
  int get failures => _good.where((g) => !g).length;

  /// It does not work now, so another one is asked first.
  bool get broken => _good.length >= 4 && failures * 2 > _good.length;
}

/// Pieces of the map from far, for places that no region covers. First what was kept, then the quicker source; when that one
/// takes long, the other one is asked too and the first answer counts. So both are measured while the app is used.
class OnlinePieces implements FarPieces {
  OnlinePieces({required this.sources, required this.cache, this.fresh = const Duration(days: 45), this.onKept});

  final List<PieceSource> sources;
  final Future<YfCache?> cache;

  /// After this time a kept piece is still shown at once, and a new one is loaded behind it.
  final Duration fresh;
  final void Function()? onKept;

  late final Map<PieceSource, Pace> pace = {for (final s in sources) s: Pace()};

  /// All that was loaded, whoever it came from: what the person waits for.
  final Pace waited = Pace();

  /// Loading pieces from far is too slow or does not work. A region around the person makes it good: see `auto.dart`.
  final ValueNotifier<bool> slow = ValueNotifier(false);

  /// How many are being loaded for the screen.
  final ValueNotifier<int> open = ValueNotifier(0);

  /// Milliseconds until the first map was whole, null until then.
  int? firstMap;
  Stopwatch? _first;
  Timer? _firstLate;

  final Map<(int, int, int), _Load> _loads = {};

  /// The rule for "slow": the middle of the last 20 pieces took more than this.
  static const tooLong = 700, firstTooLong = Duration(seconds: 3);

  @override
  Future<PieceAnswer> piece(int z, int x, int y, Future<void> cancelled) => _piece(z, x, y, cancelled, seen: true);

  /// Loads it into the store, for later. Gives back whether it is there now.
  Future<bool> ahead(int z, int x, int y, Future<void> cancelled) async {
    try {
      await _piece(z, x, y, cancelled, seen: false);
      return true;
    } on Object {
      return false;
    }
  }

  Future<PieceAnswer> _piece(int z, int x, int y, Future<void> cancelled, {required bool seen}) async {
    final c = await cache, at = (z, x, y);
    final old = await c?.get_(z: z, x: x, y: y);
    if (old != null) {
      if (seen && Clock.unix - old.when > fresh.inSeconds)
        unawaited(_take(at, cancelled, seen: false).then((_) {}, onError: (_) {}));
      return old.bytes.isEmpty ? const NoPiece() : Piece(old.bytes);
    }
    final b = await _take(at, cancelled, seen: seen);
    return b == null ? const NoPiece() : Piece(b);
  }

  Future<Uint8List?> _take((int, int, int) at, Future<void> cancelled, {required bool seen}) async {
    if (seen) _waits(1);
    try {
      while (true) {
        final l = _loads[at] ??= _Load(this, at);
        try {
          return await l.join(cancelled);
        } on _GivenUp {
          if (identical(_loads[at], l)) _loads.remove(at); // by those before, just when this one came: once more
        }
      }
    } finally {
      if (seen) _waits(-1);
    }
  }

  void _waits(int n) {
    if (_first == null) {
      _first = Stopwatch()..start();
      _firstLate = Timer(firstTooLong, () => slow.value = true);
    }
    open.value += n;
    if (open.value == 0 && firstMap == null) {
      firstMap = _first!.elapsedMilliseconds;
      _firstLate?.cancel();
    }
  }

  /// The quicker one first. One that was not measured yet counts as quick, in the order of the list.
  List<PieceSource> get order {
    final l = [...sources];
    int worth(PieceSource s) => (pace[s]!.broken ? 100000 : 0) + (pace[s]!.median ?? 250);
    return l..sort((a, b) {
      final d = worth(a) - worth(b);
      return d == 0 ? sources.indexOf(a) - sources.indexOf(b) : d;
    });
  }

  /// The answer, and whether it is sure when there is nothing.
  Future<(Uint8List?, bool)> _race((int, int, int) at, Future<void> cancelled) async {
    final l = order, done = Completer<(Uint8List?, bool)>(), clock = Stopwatch()..start();
    final stops = <Completer<void>>[], waits = <PieceSource, Stopwatch>{};
    var next = 0, running = 0, empty = false, over = false;
    Timer? later;
    late AppFailure last;
    late void Function() start;
    // Nobody wants it any more, or somebody has given it: then the others need not go on, and nobody else is asked.
    void ends([Completer<void>? but]) {
      over = true;
      for (final c in stops) {
        if (c != but && !c.isCompleted) c.complete();
      }
    }

    void without() {
      running--;
      if (done.isCompleted) return;
      start();
      if (running > 0) return;
      empty ? done.complete((null, false)) : done.completeError(last);
    }

    cancelled.then((_) => ends());
    start = () {
      later?.cancel();
      if (next >= l.length || done.isCompleted || over && next > 0) return;
      final s = l[next++], p = pace[s]!, w = Stopwatch()..start();
      final mine = Completer<void>();
      stops.add(mine);
      waits[s] = w;
      if (over) mine.complete();
      running++;
      s
          .piece(at.$1, at.$2, at.$3, mine.future)
          .then(
            (b) {
              if (waits.remove(s) != null) p.took(w.elapsedMilliseconds);
              if (b == null && !s.sure) {
                empty = true; // only who knows it may say that there is nothing
                return without();
              }
              if (done.isCompleted) return;
              done.complete((b, true));
              ends(mine);
              // Who was asked before and has not answered took at least so long. A server that hangs would never be measured.
              for (final MapEntry(key: other, value: w) in waits.entries) {
                pace[other]!.took(w.elapsedMilliseconds);
              }
              waits.clear();
            },
            onError: (Object e) {
              last = AppFailure.of(e);
              if (waits.remove(s) != null && !last.stopped && last is! OnlyOffline) p.failed();
              without();
            },
          );
      // Twice as long as usual is long: then the other one is asked too. Not sooner, because on a weak line two answers for one piece
      // take the room of the next one.
      later = Timer(Duration(milliseconds: ((p.median ?? 400) * 2).clamp(500, 2500)), start);
    };
    start();
    try {
      final b = await done.future;
      _judge(clock.elapsedMilliseconds);
      return b;
    } on AppFailure catch (e) {
      if (e is! OnlyOffline && !e.stopped) _judge(null);
      rethrow;
    } finally {
      later?.cancel();
    }
  }

  void _judge(int? ms) {
    ms == null ? waited.failed() : waited.took(ms);
    if (waited.failures >= 6) slow.value = true;
    if (waited.count >= 20) {
      final m = waited.median!;
      if (m > tooLong) slow.value = true;
      if (m < tooLong ~/ 2 && waited.failures < 3) slow.value = false;
    }
  }

  void close() {
    _firstLate?.cancel();
    for (final l in [..._loads.values]) {
      l.stop();
    }
    slow.dispose();
    open.dispose();
  }
}

/// Those who wanted a piece gave it up, and somebody new came at the same moment.
class _GivenUp implements Exception {}

/// One piece on its way, for all who wait for it. What was asked for already comes in and is kept, also when the map has moved on:
/// the person often comes back, and to end it would close the line to the server.
class _Load {
  _Load(this.of, this.at) {
    _done = _run();
    unawaited(_done.then((_) {}, onError: (_) {}));
  }
  final OnlinePieces of;
  final (int, int, int) at;
  late final Future<Uint8List?> _done;
  final _stop = Completer<void>();
  int _waiting = 0;

  Future<Uint8List?> join(Future<void> cancelled) {
    _waiting++;
    final out = Completer<Uint8List?>();
    void leave() {
      if (out.isCompleted) return;
      out.completeError(AppFailure('stopped', w('Stopped.')));
      if (--_waiting == 0) stop();
    }

    cancelled.then((_) => leave());
    _done.then(
      (b) => out.isCompleted ? null : out.complete(b),
      onError: (Object e) {
        if (out.isCompleted) return;
        out.completeError(e is AppFailure && e.stopped && _stop.isCompleted ? _GivenUp() : e);
      },
    );
    return out.future;
  }

  void stop() {
    if (!_stop.isCompleted) _stop.complete();
  }

  Future<Uint8List?> _run() async {
    try {
      final (b, sure) = await of._race(at, _stop.future);
      final c = await of.cache;
      if (c != null && (b != null || sure)) {
        unawaited(
          c
              .put(z: at.$1, x: at.$2, y: at.$3, bytes: b ?? Uint8List(0), when: Clock.unix)
              .catchError((Object e) => Log.warn('pieces', e)),
        );
      }
      return b;
    } finally {
      if (of._loads[at] == this) of._loads.remove(at);
    }
  }
}

/// Pieces that were seen online stay on the device: 512 MB, and what nobody looked at goes first.
final pieceCacheProvider = FutureProvider<YfCache?>((ref) async {
  try {
    return await YfCache.open(file: '${Folder.folder('world').path}/pieces', most: 512 << 20);
  } on Object catch (e) {
    Log.warn('pieces', e); // no room, or no right to write: the map still comes, and is not kept
    return null;
  }
});

final onlinePiecesProvider = Provider<OnlinePieces>((ref) {
  final world = ref.watch(worldNowProvider);
  final o = OnlinePieces(
    // OpenFreeMap gives each piece in one answer from a server near the person. Our own files lie on GitHub: a place that this
    // device has not seen before takes several answers there, one after the other. So they are the second to be asked, and the
    // first as soon as they turn out to be quicker.
    sources: [OpenPieces(ref.watch(clientProvider)), OwnPieces(world.planet)],
    cache: ref.watch(pieceCacheProvider.future),
  );
  ref.onDispose(o.close);
  // The list of the world files could not be had before: with a new connection it is asked for again.
  ref.listen(lineProvider, (was, now) {
    if (was == Line.none && now != Line.none) {
      if (ref.read(worldListProvider).hasError) ref.invalidate(worldListProvider);
      ref.read(piecesProvider.notifier).again();
    }
  });
  return o;
});

/// The pieces that will be seen next: around the view, one zoom deeper in its middle, and along a way.
List<(int, int, int)> nextPieces(Cam cam, Size view, {int deepest = 15}) {
  final z = cam.zoom.floor().clamp(0, deepest), n = 1 << z;
  final scale = 512 * math.pow(2, cam.zoom - z);
  final (x, y) = tileOf(cam.at, z);
  final wide = (view.width / scale / 2).ceil(), high = (view.height / scale / 2).ceil();
  final out = <(int, int, int)>[];
  if (z < deepest) {
    final (a, b) = tileOf(cam.at, z + 1);
    for (final (i, j) in const [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]) {
      if (b + j >= 0 && b + j < n * 2) out.add((z + 1, (a + i) % (n * 2), b + j));
    }
  }
  for (var j = -high - 1; j <= high + 1; j++) {
    for (var i = -wide - 1; i <= wide + 1; i++) {
      if (y + j < 0 || y + j >= n) continue;
      out.add((z, (x + i) % n, y + j));
    }
  }
  return out;
}

/// The pieces under the next [metres] of a way, from where somebody is on it: those of the streets first.
List<(int, int, int)> piecesOnWay(List<Point> line, Point at, {double metres = 8000}) {
  if (line.isEmpty) return const [];
  var start = 0, best = double.infinity;
  for (var i = 0; i < line.length; i++) {
    final d = metresBetween(line[i], at);
    if (d < best) (start, best) = (i, d);
  }
  final out = <(int, int, int)>{};
  void put(Point p) {
    for (final z in const [15, 14]) {
      out.add((z, tileOf(p, z).$1, tileOf(p, z).$2));
    }
  }

  put(line[start]);
  var left = metres;
  for (var i = start; i + 1 < line.length && left > 0; i++) {
    final a = line[i], d = metresBetween(a, line[i + 1]), way = bearingTo(a, line[i + 1]);
    // A long straight part has points only at its ends.
    for (var m = 400.0; m < d && m < left; m += 400) {
      put(goFrom(a, way, m));
    }
    left -= d;
    if (left > 0) put(line[i + 1]);
  }
  return out.toList();
}

/// Loads ahead while nothing else is wanted, and only when the connection costs nothing.
final aheadProvider = Provider<Ahead>((ref) {
  final a = Ahead(ref);
  ref.onDispose(a.close);
  return a;
});

class Ahead {
  Ahead(this._ref) {
    _pieces.open.addListener(_change);
    _hands.cam.addListener(_change);
  }
  final Ref _ref;
  Timer? _soon;
  Completer<void> _stop = Completer();
  List<Point> _way = const [];

  /// No more than so many in one rest of the map.
  static const most = 24;

  OnlinePieces get _pieces => _ref.read(onlinePiecesProvider);
  MapHands get _hands => _ref.read(mapProvider);

  /// The way that is being driven: its next kilometres are loaded early, also on mobile data, because they will be needed. Without
  /// points it ends.
  void along(List<Point> line) {
    _way = line;
    _had.clear();
    _drive?.cancel();
    _drive = null;
    if (YfMap.plain || line.length < 2) return;
    _drive = Timer.periodic(const Duration(seconds: 10), (_) => _next());
    _next();
  }

  Timer? _drive;
  final Set<(int, int, int)> _had = {};
  bool _busy = false;

  Future<void> _next() async {
    final at = _ref.read(meProvider).at ?? _way.firstOrNull;
    if (_busy || at == null) return;
    _busy = true;
    try {
      final tiles = (await _ref.read(engineProvider.future)).tiles;
      for (final t in piecesOnWay(_way, at)) {
        if (!_had.add(t) || await tiles?.get_(z: t.$1, x: t.$2, y: t.$3) != null) continue;
        if (await _pieces.ahead(t.$1, t.$2, t.$3, Completer<void>().future)) continue;
        _had.remove(t); // no connection now: the next look tries again
        return;
      }
    } finally {
      _busy = false;
    }
  }

  void _change() {
    if (!_stop.isCompleted) _stop.complete();
    _soon?.cancel();
    if (YfMap.plain) return; // no map, nothing to load ahead
    _soon = Timer(const Duration(milliseconds: 700), _go);
  }

  Future<void> _go() async {
    final cam = _hands.cam.value;
    if (cam == null || _pieces.open.value > 0) return;
    if (!_ref.read(mayLoadProvider)) return;
    final stop = _stop = Completer<void>();
    final v = PlatformDispatcher.instance.views.firstOrNull;
    final size = v == null ? const Size(400, 800) : v.physicalSize / v.devicePixelRatio;
    final list = nextPieces(cam, size);
    final tiles = (await _ref.read(engineProvider.future)).tiles;
    var count = 0;
    Future<void> one(Iterator<(int, int, int)> it) async {
      while (!stop.isCompleted && count < most && it.moveNext()) {
        final (z, x, y) = it.current;
        if (await tiles?.get_(z: z, x: x, y: y) != null) continue;
        count++;
        if (!await _pieces.ahead(z, x, y, stop.future)) return;
      }
    }

    final it = list.iterator;
    await Future.wait([one(it), one(it)]);
  }

  void close() {
    _soon?.cancel();
    _drive?.cancel();
    if (!_stop.isCompleted) _stop.complete();
  }
}
