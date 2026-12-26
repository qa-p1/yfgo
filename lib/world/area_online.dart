import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import 'far.dart';
import 'maker.dart';
import 'online.dart';
import 'regions.dart';

/// Search and streets around a point where no region is saved: small parts of our world files, loaded when somebody searches
/// or asks for a way there. They lie in the folder `near`, belong to the [Engine] like a region, and the oldest go.
final areaOnlineProvider = Provider<AreaOnline>(AreaOnline.new);

class AreaOnline {
  AreaOnline(this._ref);
  final Ref _ref;
  final Map<String, Future<bool>> _coming = {};

  /// So many areas stay, and no more bytes than this.
  static const most = 24, mostBytes = 600 << 20;

  /// Ways longer than this are not made from pieces of the world files while somebody waits.
  static const longest = 60000.0;

  /// Squares in which the world files have nothing, such as the sea.
  final Set<String> _bare = {};

  /// How far around a point its places are loaded, at the least.
  static const around = 3000.0;

  /// So many bytes of a large city come first: its thirty thousand best known places, in a second or two. All of New York are eleven
  /// megabytes and three hundred thousand places, which take a phone half a minute.
  static int first = 1 << 20;

  /// The index of all that is here, with the places around [at] in it. Null when they cannot be had.
  ///
  /// The world files hold their places in squares of a quarter of a degree. Each square is one area, so walking on inside of it loads
  /// nothing again, and a name is found in the whole town and not only in the next streets. The square of the point itself decides;
  /// those beside it, when the point is closer than [reach] to its edge, are loaded at the same time.
  ///
  /// Of a large city the best known places come first, and then the others. Who only shows what is around, such as the map, takes
  /// the best known ones and does not load the rest: [whole] is false.
  Future<YfIndex?> index(Point at, {bool whole = true, double reach = around}) async {
    await _ref.read(nearAreasProvider.notifier).ready;
    final e = await _ref.read(engineProvider.future);
    if (e.regions.any((r) => !r.auto) && Engine(regions: [...e.regions.where((r) => !r.auto)]).covers(at))
      return e.index;
    final north = reach / 111320, east = north / math.max(0.05, math.cos(at.$2 * math.pi / 180));
    final own = _square(at);
    final beside = {
      for (final (x, y) in const [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)])
        _square((at.$1 + x * east, at.$2 + y * north)),
    }..remove(own);
    // What is nearest comes first, alone, so that somebody who waits sees the places next to them before those further away. And what
    // people look for most comes before what few know.
    final ok = await _load(own, whole: false);
    if (!ok && !_bare.contains(_idOf(own))) return null;
    await Future.wait([for (final s in beside) _load(s, whole: false)]);
    if (whole) {
      if (!await _load(own, whole: true) && !_bare.contains(_idOf(own))) return null;
      for (final s in beside) {
        await _load(s, whole: true);
      }
    }
    if (_bare.contains(_idOf(own)) && beside.every((s) => _bare.contains(_idOf(s)))) return null;
    return (await _ref.read(engineProvider.future)).index;
  }

  /// Whether the world files have nothing there, such as in the sea.
  bool isBare(Point at) => _bare.contains(_idOf(_square(at)));

  /// The best known places there, or what is known at all when nothing can be loaded now. They answer most questions, such as
  /// what is around, and are there in a moment. Who has to know every small thing asks for the [whole], and for so long as it is
  /// worth to [wait].
  Future<YfIndex?> best(Point at, {bool whole = false, Duration wait = const Duration(seconds: 25)}) async {
    final i = await index(at, whole: whole).timeout(wait, onTimeout: () => null).catchError((_) => null);
    return i ?? (await _ref.read(engineProvider.future)).index;
  }

  /// What is there as it comes: the best known places of a large city first, and then all of them. Null when they cannot be had.
  Stream<YfIndex?> growing(Point at) async* {
    final first = await index(at, whole: false);
    yield first;
    if (first == null) return;
    final all = await index(at);
    if (all != null && !identical(all, first)) yield all;
  }

  /// A place by its number. All of a large city are only loaded when the best known ones do not have it.
  Future<YfPlace?> place(int id, Point at) async {
    for (final whole in const [false, true]) {
      final p = await (await best(at, whole: whole))?.place(id: id, lon: at.$1, lat: at.$2);
      if (p != null) return p;
    }
    return null;
  }

  static (int, int) _square(Point at) =>
      ((((at.$1 + 180) % 360) * 4).floor().clamp(0, 1439), ((at.$2 + 90) * 4).floor().clamp(0, 719));
  static String _idOf((int, int) s) => 'q${s.$1}_${s.$2}';

  /// The same square with only its best known places.
  static String _frontOf((int, int) s) => 'h${s.$1}_${s.$2}';
  static final _front = RegExp(r'^h\d+_\d+$');

  bool _has(String id) => _ref.read(nearAreasProvider).any((r) => r.id == id);

  /// Loads a square, or its beginning. True when it is there.
  Future<bool> _load((int, int) s, {required bool whole}) async {
    final all = _idOf(s), front = _frontOf(s);
    if (_bare.contains(all)) return false;
    if (_has(all) || !whole && _has(front)) return true;
    final west = s.$1 / 4 - 180, south = s.$2 / 4 - 90;
    final shape = YfShape.borders(
      rings: [
        [(west, south), (west + 0.25, south), (west + 0.25, south + 0.25), (west, south + 0.25)],
      ],
    );
    // The core also loads squares that a shape almost touches, so its middle asks for this one alone.
    final only = YfShape.circle(lon: west + 0.125, lat: south + 0.125, metres: 1000);
    // Whether it is large is in the list of the world's places. Most squares are small and come as a whole at once.
    var large = false;
    if (!whole) {
      try {
        final places = (await _ref.read(worldNowProvider).list()).places;
        final l = places?.list == null ? null : await worldPlaces(_ref.read(clientProvider), places!, why: Why.search);
        large = l != null && await l.bytes(shape: only) > first * 3 ~/ 2;
      } on Object catch (e) {
        Log.say('near', '$e');
        return false;
      }
    }
    return _once(
      large ? front : all,
      () => _make(large ? front : all, shape, Part.places, (m, to) async {
        // What came first is not loaded again.
        final before = Directory('${Folder.folder('near').path}/$front/places.part');
        if (!large && await before.exists() && !await Directory('${m.wish.folder.path}/places.part').exists()) {
          await m.wish.folder.create(recursive: true);
          await before.rename('${m.wish.folder.path}/places.part');
        }
        final n = await m.placesAlone(to, only, most: large ? first : null);
        if (n == 0) _bare.add(all);
        return n;
      }),
    );
  }

  /// Loads the streets around and between some points. True when they are there.
  Future<bool> roads(List<Point> through) async {
    if (through.isEmpty) return false;
    final e = await _ref.read(engineProvider.future);
    if (through.every((p) => e.covers(p, Part.routes))) return true;
    var far = 0.0;
    for (var i = 1; i < through.length; i++) {
      far += metresBetween(through[i - 1], through[i]);
    }
    if (far > longest) return false;
    final shape = YfShape.band(
      line: through.length == 1 ? [through.first, through.first] : through,
      metres: 2500 + far * 0.2,
      stops: [for (final p in through) YfStopAt(lon: p.$1, lat: p.$2, metres: 2500)],
    );
    final id =
        'r${Object.hashAll([for (final p in through) (p.$1 * 100).round(), for (final p in through) (p.$2 * 100).round()]).toRadixString(36).replaceAll('-', 'm')}';
    return _once(id, () => _make(id, shape, Part.routes, (m, to) => m.routesAlone(to)));
  }

  Future<bool> _once(String id, Future<bool> Function() f) => _coming[id] ??= f().whenComplete(() {
    _coming.remove(id);
  });

  Future<bool> _make(String id, YfShape shape, Part part, Future<Object> Function(RegionMaker, String to) f) async {
    if (_ref.read(settingsProvider.notifier).get(onlyOffline)) return false;
    try {
      final now = _ref.read(worldNowProvider), world = await now.list(), root = Folder.folder('near');
      final wish = Wish(id: id, name: '', shape: shape.toJson(), parts: {part}, root: root, auto: true);
      final m = RegionMaker(
        client: _ref.read(clientProvider),
        wish: wish,
        world: world,
        planet: now.planet,
        tell: (_, _, _) {},
        why: part == Part.places ? Why.search : Why.way,
        // The map that is looked at comes first. Somebody who waits for a way or a search waits for this too, so not for long.
        calm: () async {
          final open = _ref.read(onlinePiecesProvider).open;
          for (var i = 0; i < 60 && open.value > 0; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        },
      );
      final r = Region(
        folder: wish.folder,
        id: id,
        name: '',
        shape: wish.shape,
        parts: const {},
        made: world.made.millisecondsSinceEpoch ~/ 1000,
        auto: true,
      );
      final made = await f(m, r.file(part));
      if (made == false || made == 0 && part == Part.places) return false;
      final limits = File(r.file(Part.limits)), known = part == Part.routes && await m.limitsAlone(limits.path);
      await r
          .copy(
            parts: {part: await File(r.file(part)).length(), if (known) Part.limits: await limits.length()},
            versions: {part: m.version(part)},
          )
          .save();
      // What was loaded is in the index now. The beginning of a square stays: the rest may follow.
      final raw = Directory('${wish.folder.path}/places.part');
      if (!_front.hasMatch(id) && await raw.exists()) await raw.delete(recursive: true);
      await _tidy(root, id);
      await _ref.read(nearAreasProvider.notifier).again();
      return true;
    } on Object catch (e) {
      Log.say('near', '$e');
      return false;
    }
  }

  /// The oldest areas go, and those older than two months.
  Future<void> _tidy(Directory root, String but) async {
    final l = <(int, Directory, int)>[];
    await for (final d in root.list()) {
      if (d is! Directory || d.path.endsWith(but)) continue;
      final f = File('${d.path}/region.json');
      var bytes = 0;
      await for (final x in d.list(recursive: true)) {
        if (x is File) bytes += await x.length();
      }
      l.add((await f.exists() ? (await f.lastModified()).millisecondsSinceEpoch ~/ 1000 : 0, d, bytes));
    }
    l.sort((a, b) => b.$1.compareTo(a.$1));
    var all = 0;
    for (final (i, (kept, d, bytes)) in l.indexed) {
      if (_coming.keys.any(d.path.endsWith)) continue;
      // Areas of an older yfgo were circles with `p`; the squares have the same places.
      final old = d.uri.pathSegments.where((s) => s.isNotEmpty).last.startsWith('p');
      final id = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final done = _front.hasMatch(id) && l.any((x) => x.$1 > 0 && x.$2.path.endsWith('q${id.substring(1)}'));
      if (!old && !done && i < most - 1 && (all += bytes) < mostBytes && Clock.unix - kept < 60 * 86400) continue;
      try {
        await d.delete(recursive: true);
      } on Object catch (e) {
        Log.warn('near', e);
      }
    }
  }

  /// What all of them weigh, and their end.
  Future<int> bytes() async => _ref.read(nearAreasProvider).fold<int>(0, (a, r) => a + r.size);
  Future<void> clear() async {
    final d = Folder.folder('near');
    if (await d.exists()) await d.delete(recursive: true);
    await _ref.read(nearAreasProvider.notifier).again();
  }
}
