import 'dart:async';
import 'dart:io';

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
import 'regions.dart';

/// Search and streets around a point where no region is saved: small parts of our world files, loaded when somebody searches
/// or asks for a way there. They lie in the folder `near`, belong to the [Engine] like a region, and the oldest go.
final areaOnlineProvider = Provider<AreaOnline>(AreaOnline.new);

class AreaOnline {
  AreaOnline(this._ref);
  final Ref _ref;
  final Map<String, Future<bool>> _coming = {};

  /// So many areas stay.
  static const most = 24;

  /// Ways longer than this are not made from pieces of the world files while somebody waits.
  static const longest = 60000.0;

  /// The index of all that is here, with the places around [at] in it. Null when they cannot be had.
  Future<YfIndex?> index(Point at) async {
    final e = await _ref.read(engineProvider.future);
    if (e.covers(at)) return e.index;
    // A net of 2 km: every point of a mesh has 3 km around it, so an area that is there is never made again while it is open.
    final x = (at.$1 * 50).round(), y = (at.$2 * 50).round();
    final shape = YfShape.circle(lon: x / 50, lat: y / 50, metres: 4700);
    final id = 'p${x}_$y';
    if (!await _once(id, () => _make(id, shape, Part.places, (m, to) => m.placesAlone(to)))) return null;
    return (await _ref.read(engineProvider.future)).index;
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
      final world = await _ref.read(worldListProvider.future), root = Folder.folder('near');
      final wish = Wish(id: id, name: '', shape: shape.toJson(), parts: {part}, root: root, auto: true);
      final m = RegionMaker(
        client: _ref.read(clientProvider),
        wish: wish,
        world: world,
        planet: () => _ref.read(farPlanetProvider.future),
        tell: (_, _, _) {},
        why: part == Part.places ? Why.search : Why.way,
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
    final l = <(int, Directory)>[];
    await for (final d in root.list()) {
      if (d is! Directory || d.path.endsWith(but)) continue;
      final f = File('${d.path}/region.json');
      l.add((await f.exists() ? (await f.lastModified()).millisecondsSinceEpoch ~/ 1000 : 0, d));
    }
    l.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (i, (kept, d)) in l.indexed) {
      if (_coming.keys.any(d.path.endsWith)) continue;
      if (i < most - 1 && Clock.unix - kept < 60 * 86400) continue;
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
