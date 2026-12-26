import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/pack.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/bridge/api/tiles.dart';
import '../core/bridge/api/transit.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/words/words.dart';
import 'far.dart';
import 'feeds.dart';
import 'regions.dart';
import 'shelf.dart';
import 'wiki.dart';

/// What somebody wants to keep: written to `wish.json` in the folder of the region, so that a download goes on after the app
/// was closed at any moment.
class Wish {
  const Wish({
    required this.id,
    required this.name,
    required this.shape,
    required this.parts,
    required this.root,
    this.deepest = 15,
    this.auto = false,
    this.update = false,
    this.languages = const ['en'],
  });

  factory Wish.fromJson(Directory root, Map<String, Object?> j) => Wish(
    id: j['id']! as String,
    name: '${j['name'] ?? ''}',
    shape: jsonEncode(j['shape']),
    parts: {for (final p in j['parts'] as List? ?? const []) ?Part.values.asNameMap()['$p']},
    root: root,
    deepest: (j['deepest'] as num? ?? 15).toInt(),
    auto: j['auto'] == true,
    update: j['update'] == true,
    languages: [
      for (final l in j['languages'] as List? ?? const ['en']) '$l',
    ],
  );

  final String id, name;

  /// JSON of `YfShape`.
  final String shape;
  final Set<Part> parts;

  /// The folder that the region's folder is in.
  final Directory root;
  final int deepest;

  /// yfgo wants it by itself: it waits for the map on the screen, and for a connection that costs nothing.
  final bool auto;

  /// The region is there and gets newer.
  final bool update;
  final List<String> languages;

  Directory get folder => Directory('${root.path}/$id');
  File get file => File('${folder.path}/wish.json');

  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'name': name,
    'shape': jsonDecode(shape),
    'parts': [for (final p in parts) p.name],
    'deepest': deepest,
    'auto': auto,
    'update': update,
    'languages': languages,
  };

  Future<void> save() => Folder.write(file, utf8.encode(jsonEncode(toJson())));
}

/// Where heights come from: one file for the world, read by ranges like our own map.
final heightsFile = Uri.parse('https://download.mapterhorn.com/planet.pmtiles');

/// Satellite pictures of 2016 by EOX (CC BY 4.0).
Uri satelliteAddress(int z, int x, int y) =>
    Uri.parse('https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless_3857/default/g/$z/$y/$x.jpg');

/// Makes the files of one region, part by part, the small and useful ones first. Everything it loads it asks for in ranges;
/// stopped or killed at any moment, the next call goes on from there.
class RegionMaker {
  RegionMaker({
    required this.client,
    required this.wish,
    required this.world,
    required this.planet,
    required this.tell,
    this.calm,
    this.others = const [],
    this.why = Why.offline,
  });

  final YfClient client;
  final Wish wish;
  final WorldList world;
  final Future<FarPlanet> Function() planet;

  /// Hears how far a part is, in bytes.
  final void Function(Part part, int done, int all) tell;

  /// Waited for before each request: the map on the screen goes first.
  final Future<void> Function()? calm;

  /// Other regions: pieces that they have are not loaded again.
  final List<Region> others;
  final Why why;

  final _stop = YfStop();
  final _off = Completer<void>();
  bool get stopped => _off.isCompleted;

  void stop() {
    if (!stopped) _off.complete();
    _stop.stop();
  }

  void _check() {
    if (stopped) throw AppFailure('stopped', w('Stopped.'));
  }

  /// The small and useful ones first: a map, then what to find on it, then the ways.
  static const order = [
    Part.map,
    Part.places,
    Part.routes,
    Part.limits,
    Part.times,
    Part.heights,
    Part.stories,
    Part.photos,
    Part.satellite, //
  ];

  /// How many ranges come side by side.
  static const atOnce = 2;

  bool _wants(Part p) => wish.parts.contains(p == Part.limits ? Part.routes : p);

  String _path(String name) => '${wish.folder.path}/$name';

  /// Which data a part would be made from today.
  String version(Part p) => switch (p) {
    Part.map => world.map.id,
    Part.limits when world.limits == null => 'none',
    Part.routes || Part.places || Part.limits => world.made.toIso8601String().substring(0, 10),
    Part.heights || Part.satellite => '1',
    Part.stories || Part.photos || Part.times => world.made.toIso8601String().substring(0, 7),
  };

  /// Makes all parts that are wanted and not there in this version. [now] is the region as it is, null for a new one.
  /// [made] hears the region after each part, so that a map is there before its streets are.
  Future<Region> run(Region? now, Future<void> Function(Region) made) async {
    await wish.folder.create(recursive: true);
    var r =
        now ??
        Region(folder: wish.folder, id: wish.id, name: wish.name, shape: wish.shape, parts: const {}, auto: wish.auto);
    r = r.copy(name: wish.name, shape: wish.shape, auto: wish.auto);
    final sameShape = now == null || jsonEncode(jsonDecode(now.shape)) == jsonEncode(jsonDecode(wish.shape));
    for (final p in order) {
      if (!_wants(p)) continue;
      final v = version(p);
      if (sameShape && r.versions[p] == v && await File(r.file(p)).exists()) continue;
      _check();
      // The name of the usual file, or one beside it while the old file is in use.
      final usual = Region.usualName(p);
      final name = await File(_path(usual)).exists() && r.names[p] != usual
          ? usual
          : r.parts.containsKey(p)
          ? '${Clock.unix}-$usual'
          : usual;
      final to = await _name(p, r, name);
      List<String>? uses;
      final ok = await switch (p) {
        Part.map => _map(r, to).then((u) {
          uses = u;
          return true;
        }),
        Part.places => _places(r, to),
        Part.routes => _routes(to),
        Part.heights => _heights(to),
        Part.satellite => _satellite(to),
        Part.stories => _stories(r, to),
        Part.photos => _photos(r, to),
        Part.times => _times(to),
        Part.limits => _limits(to),
      };
      final f = File(to);
      // Some places have no timetable and no story: then the part is there and empty, and says so.
      final size = ok && await f.exists() ? await f.length() : 0;
      r = r.copy(
        parts: {...r.parts, if (size > 0) p: size}..removeWhere((k, _) => k == p && size == 0),
        versions: {...r.versions, p: v},
        names: {...r.names, p: to.split('/').last},
        uses: uses,
        made: p == Part.map ? world.made.millisecondsSinceEpoch ~/ 1000 : null,
      );
      await r.save();
      await made(r);
    }
    // What the person does not want any more.
    final gone = [
      for (final p in r.parts.keys)
        if (!_wants(p)) p,
    ];
    if (gone.isNotEmpty) {
      r = r.copy(parts: {...r.parts}..removeWhere((k, _) => gone.contains(k)));
      await r.save();
      await made(r);
    }
    await Folder.remove(wish.file);
    await tidy(r);
    return r;
  }

  /// The file of a part that was begun keeps its name, so it is found again after a stop.
  Future<String> _name(Part p, Region r, String fresh) async {
    final f = File(_path('names.json'));
    var j = <String, Object?>{};
    try {
      if (await f.exists()) j = (jsonDecode(await f.readAsString()) as Map).cast();
    } on Object {
      j = {};
    }
    final old = j[p.name];
    if (old is List && old.length == 2 && old[0] == version(p) && '${old[1]}' != r.names[p]) return _path('${old[1]}');
    j[p.name] = [version(p), fresh];
    await Folder.write(f, utf8.encode(jsonEncode(j)));
    return _path(fresh);
  }

  /// Removes what no part uses any more. On Windows a file that is open stays until the next time.
  static Future<void> tidy(Region r) async {
    final keep = {'region.json', for (final p in r.parts.keys) r.names[p] ?? Region.usualName(p)};
    if (await File('${r.folder.path}/wish.json').exists()) return;
    await for (final f in r.folder.list()) {
      final n = f.path.split(Platform.pathSeparator).last.split('/').last;
      if (keep.contains(n)) continue;
      try {
        await f.delete(recursive: true);
      } on Object catch (e) {
        Log.say('regions', 'left $n: ${e.runtimeType}');
      }
    }
  }

  // Loading.

  /// Loads all ranges, two at a time. What fails because of the connection is thrown at the end, after the others are in.
  /// Up to so many bytes in one request where somebody looks at the map meanwhile: between two of them it goes first, and a
  /// weak line loses little.
  static const bite = 1 << 20;

  /// Three of them side by side: each waits a while for the server before it begins, and the line is free meanwhile.
  Future<Uint8List> _whole(FarFile far, YfRange r) async {
    const limit = Duration(minutes: 4);
    if (calm == null || r.to - r.from <= bite) return far.read(r.from, r.to, cancelled: _off.future, limit: limit);
    final out = Uint8List(r.to - r.from);
    var next = r.from;
    Future<void> one() async {
      while (next < r.to) {
        final a = next, b = next = math.min(a + bite, r.to);
        await calm!();
        _check();
        out.setAll(a - r.from, await far.read(a, b, cancelled: _off.future, limit: limit));
      }
    }

    // The first that fails ends it. The others find out at their next bite.
    await Future.wait([one(), one(), one()], eagerError: true, cleanUp: (_) {}).catchError((Object e) {
      next = r.to;
      throw e;
    });
    return out;
  }

  Future<void> _ranges(FarFile far, List<YfRange> l, Future<void> Function(int from, Uint8List b) give) async {
    final it = l.iterator;
    Object? bad;
    Future<void> one() async {
      while (bad == null && !stopped && it.moveNext()) {
        final r = it.current;
        try {
          await calm?.call();
          for (var round = 0; ; round++) {
            final b = await _whole(far, r);
            try {
              await give(r.from, b);
              break;
            } on YfError catch (e) {
              if (e.code != 'broken' || round > 2) rethrow; // damaged on the way: once more
              Log.warn('offline', e.text);
            }
          }
        } on Object catch (e) {
          bad ??= e;
        }
      }
    }

    await Future.wait([for (var i = 0; i < atOnce; i++) one()]);
    _check();
    if (bad != null) throw AppFailure.of(bad!);
  }

  YfShape get _shape => YfShape.fromJson(text: wish.shape);
  List<Float64List> _rings(YfShape s) => [
    for (final r in s.rings())
      Float64List.fromList([
        for (final (x, y) in r) ...[x, y],
      ]),
  ];

  Future<List<String>> _map(Region r, String to) async {
    final far = await planet();
    final note = File(_path('uses.json')); // a download that goes on does not look at the others again
    await _planet(
      far,
      Part.map,
      to,
      wish.deepest,
      (pieces) async {
        final uses = <String>[];
        for (final o in others) {
          if (o.id == wish.id || o.folder.parent.path != wish.root.path) continue; // that card may be gone tomorrow
          if (!o.parts.containsKey(Part.map) || o.versions[Part.map] != world.map.id) continue;
          final n = pieces.count();
          await pieces.leaveOut(maps: [o.file(Part.map)]);
          if (pieces.count() < n) uses.add(o.id);
        }
        await Folder.write(note, utf8.encode(jsonEncode(uses)));
      },
      old: r.parts.containsKey(Part.map) ? r.file(Part.map) : null,
      sums: world.map.sums,
    );
    try {
      return (jsonDecode(await note.readAsString()) as List).cast<String>();
    } on Object {
      return const [];
    }
  }

  /// Copies the pieces of the shape out of a far map file.
  Future<void> _planet(
    FarPlanet far,
    Part part,
    String to,
    int deepest,
    Future<void> Function(YfPieces) before, {
    String? old,
    List<Uri> sums = const [],
  }) async {
    final id = far.file.set.id, shape = _shape;
    var job = await YfJob.goOn(to: to, id: id);
    if (job == null) {
      final pieces = await piecesOf(far, shape, deepest, check: _check);
      await before(pieces);
      final known = YfSums();
      if (old != null && sums.isNotEmpty) {
        await _sums(far.file.set, sums, known, pieces);
        await pieces.markSame(oldMap: old, sums: known);
      }
      final at = pieces.aboutAt();
      _check();
      job = await YfJob.begin(
        to: to,
        id: id,
        planet: far.planet,
        pieces: pieces,
        about: await far.file.read(at.from, at.to),
        made: 0,
        shape: shape,
        oldMap: old,
        sums: known,
        stop: _stop,
      );
    }
    final p = job.progress();
    tell(part, p.done, p.all);
    final mine = FarFile(client, far.file.set, why: why);
    await _ranges(mine, await job.left(), (from, b) async {
      final p = await job!.give(from: from, bytes: b);
      tell(part, p.done, p.all);
    });
    await job.finish();
  }

  Future<void> _sums(FarSet set, List<Uri> sums, YfSums known, YfPieces pieces) async {
    for (var i = 0; i < sums.length; i++) {
      final f = FarFile(client, FarSet.one(sums[i]), why: why);
      for (var round = 0; round < 6; round++) {
        final need = await known.need(part_: i, from: i * set.part, to: (i + 1) * set.part, pieces: pieces);
        if (need.isEmpty) break;
        for (final r in need) {
          await known.give(part_: i, from: r.from, bytes: await f.read(r.from, r.to, short: true));
        }
      }
    }
  }

  Future<bool> _places(Region r, String to) async {
    final set = world.places;
    if (!r.parts.containsKey(Part.map)) return false;
    YfPlacesLoad? load;
    if (set?.list != null) {
      final list = await worldPlaces(client, set!, why: why);
      load = await YfPlacesLoad.begin(folder: _path('places.part'), world: list, shape: _shape);
      await _placesInto(set, load);
    }
    _check();
    final far = YfHowFar(), all = load?.bytes() ?? 1;
    final t = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => tell(Part.places, all + (far.part_() * all).round(), all * 2),
    );
    try {
      await yfMakeIndex(
        map: r.file(Part.map),
        places: load,
        shape: _shape,
        to: to,
        made: world.made.millisecondsSinceEpoch ~/ 1000,
        stop: _stop,
        howFar: far,
      );
    } finally {
      t.cancel();
    }
    return true;
  }

  Future<void> _placesInto(FarSet set, YfPlacesLoad load) async {
    final all = load.bytes();
    tell(Part.places, load.done(), all * 2);
    for (var round = 0; round < 4; round++) {
      final left = await load.left();
      if (left.isEmpty) return;
      await _ranges(FarFile(client, set, why: why), left, (from, b) async {
        await load.give(from: from, bytes: b);
        tell(Part.places, load.done(), all * 2);
      });
    }
  }

  /// Only the places around a point, without a map: for [Wish]es of `area_online.dart`. With [most] only the best known ones of a
  /// large city, so many bytes of them.
  Future<int> placesAlone(String to, YfShape shape, {int? most}) async {
    await wish.folder.create(recursive: true);
    final set = world.places;
    if (set?.list == null) return 0;
    final list = await worldPlaces(client, set!, why: why), folder = _path('places.part');
    final load = most == null
        ? await YfPlacesLoad.begin(folder: folder, world: list, shape: shape)
        : await YfPlacesLoad.first(folder: folder, world: list, shape: shape, most: most);
    await _placesInto(set, load);
    _check();
    return yfMakePlaces(places: load, to: to, made: world.made.millisecondsSinceEpoch ~/ 1000, stop: _stop);
  }

  Future<bool> routesAlone(String to) async {
    await wish.folder.create(recursive: true);
    return _routes(to);
  }

  /// For the same areas: the ways are good without them, too.
  Future<bool> limitsAlone(String to) async {
    try {
      return await _limits(to);
    } on Object catch (e) {
      Log.warn('limits', e);
      return false;
    }
  }

  /// Lanes, signs and limits. A world without them gives a region without them, and the app says that heights are not known.
  Future<bool> _limits(String to) async {
    final set = world.limits;
    if (set?.list == null) return false;
    final a = await client.get(set!.list!, why: why, keep: const Duration(days: 20));
    if (a.status != 200) throw AppFailure('far', w('The world files cannot be reached now.'));
    final cells = await limitCells(list: a.bytes, shapes: _rings(_shape));
    // Squares that lie side by side come together.
    final ranges = <YfRange>[];
    for (final c in cells) {
      final last = ranges.lastOrNull;
      if (last != null && c.from - last.to < 1 << 15 && c.to - last.from < 1 << 22) {
        ranges.last = YfRange(from: last.from, to: c.to);
      } else {
        ranges.add(YfRange(from: c.from, to: c.to));
      }
    }
    final got = <int, Uint8List>{};
    await _ranges(FarFile(client, set, why: why), ranges, (from, b) async => got[from] = b);
    final frames = [
      for (final c in cells)
        if (ranges.firstWhere((r) => c.from >= r.from && c.to <= r.to).from case final start)
          (c.cell, Uint8List.sublistView(got[start]!, c.from - start, c.to - start)),
    ];
    await writeLimits(cells: frames, to: to);
    return cells.isNotEmpty;
  }

  Future<bool> _routes(String to) async {
    final set = world.routes;
    if (set?.list == null) return false;
    final a = await client.get(set!.list!, why: why, keep: const Duration(days: 20));
    if (a.status != 200) throw AppFailure('far', w('The world files cannot be reached now.'));
    final shape = _shape;
    final pack = await YfPacking.open(files: routeFiles(a.json), shapes: _rings(shape), to: to);
    final kept = Directory(_path('routes.kept'))..createSync(recursive: true);
    // How much it will be is known only when the lists inside the files are here.
    final guess = (await shape.km2() * 260).round().clamp(400000, 1 << 40);
    var done = 0;
    while (true) {
      _check();
      final l = await pack.wants();
      if (l.isEmpty) break;
      final wanted = l.fold(0, (a, r) => a + r.to - r.from);
      tell(Part.routes, done, done + wanted > guess ? done + wanted : guess);
      final far = <YfRange>[];
      for (final r in l) {
        final f = File('${kept.path}/${r.from}-${r.to}');
        if (await f.exists() && await f.length() == r.to - r.from) {
          await pack.give(from: r.from, bytes: await f.readAsBytes());
          done += r.to - r.from;
        } else {
          far.add(r);
        }
      }
      await _ranges(FarFile(client, set, why: why), far, (from, b) async {
        await Folder.write(File('${kept.path}/$from-${from + b.length}'), b);
        await pack.give(from: from, bytes: b);
        done += b.length;
        tell(Part.routes, done, done > guess ? done : guess);
      });
    }
    await pack.finish(stop: _stop);
    tell(Part.routes, 1, 1);
    return true;
  }

  Future<bool> _heights(String to) async {
    final far = await heightsPlanet(client, why: why);
    await _planet(far, Part.heights, to, 12, (_) async {});
    return true;
  }

  Future<bool> _satellite(String to) async {
    final shape = _shape, deepest = satelliteDepth(shape);
    final l = await shape.pieces(lowest: 6, deepest: deepest, most: mostPictures);
    // Loaded pictures wait in a store, so that a stop loses none.
    final store = await YfCache.open(file: _path('satellite.part'), most: 2 << 30);
    final it = l.iterator;
    var done = 0, bytes = 0;
    Object? bad;
    Future<void> one() async {
      while (bad == null && !stopped && it.moveNext()) {
        final n = it.current;
        try {
          final old = await store.get_(z: n.z, x: n.x, y: n.y);
          if (old == null) {
            await calm?.call();
            final a = await client.get(satelliteAddress(n.z, n.x, n.y), why: why, cancelled: _off.future);
            if (a.status != 200) throw AppFailure('far', w('The satellite pictures cannot be reached now.'));
            await store.put(z: n.z, x: n.x, y: n.y, bytes: a.bytes, when: Clock.unix);
            bytes += a.bytes.length;
          } else {
            bytes += old.bytes.length;
          }
          done++;
          tell(Part.satellite, bytes, bytes * l.length ~/ done);
        } on Object catch (e) {
          bad ??= e;
        }
      }
    }

    await Future.wait([one(), one(), one()]);
    _check();
    if (bad != null) throw AppFailure.of(bad!);
    final out = await YfPictures.begin(
      to: to,
      lowest: 6,
      deepest: deepest,
      shape: shape,
      kind: 'jpg',
      about: jsonEncode({'attribution': 'Sentinel-2 cloudless 2016 by EOX (CC BY 4.0)'}),
    );
    for (final n in l) {
      final b = await store.get_(z: n.z, x: n.x, y: n.y);
      if (b != null) await out.put(z: n.z, x: n.x, y: n.y, picture: b.bytes);
    }
    await out.finish();
    return true;
  }

  Future<List<YfPlace>> _famous(Region r) async {
    if (!r.parts.containsKey(Part.places)) return const [];
    final i = await YfIndex.open(files: [r.file(Part.places)]);
    return i.famous(most: mostStories);
  }

  Future<bool> _stories(Region r, String to) async {
    final l = await _famous(r), f = File(to);
    final have = await _storyLines(f);
    var done = have.length, bytes = await f.exists() ? await f.length() : 0;
    for (final p in l) {
      if (have.contains(p.wikidata)) continue;
      _check();
      await calm?.call();
      final j = await storyOf(client, p.wikidata, {...wish.languages}) ?? {'q': p.wikidata};
      final line = utf8.encode('${jsonEncode(j)}\n');
      await f.writeAsBytes(line, mode: FileMode.append, flush: true);
      bytes += line.length;
      done++;
      tell(Part.stories, bytes, bytes * l.length ~/ done);
    }
    return bytes > 0;
  }

  static Future<Set<String>> _storyLines(File f) async {
    if (!await f.exists()) return {};
    final t = await f.readAsString(), out = <String>{};
    final whole = t.endsWith('\n') ? t : t.substring(0, t.lastIndexOf('\n') + 1);
    if (whole.length != t.length) await f.writeAsString(whole, flush: true); // the last line was cut
    for (final l in const LineSplitter().convert(whole)) {
      try {
        out.add('${(jsonDecode(l) as Map)['q']}');
      } on Object {
        continue;
      }
    }
    return out;
  }

  Future<bool> _photos(Region r, String to) async {
    if (!r.parts.containsKey(Part.stories)) return false;
    final urls = <String>[];
    for (final l in await File(r.file(Part.stories)).readAsLines()) {
      try {
        for (final p in (jsonDecode(l) as Map)['photos'] as List? ?? const []) {
          urls.add('${(p as Map)['small']}');
        }
      } on Object {
        continue;
      }
    }
    final shelf = await Shelf.open(File(to));
    var done = shelf.count, bytes = await File(to).exists() ? await File(to).length() : 0;
    for (final u in urls) {
      if (shelf.has(u)) continue;
      _check();
      await calm?.call();
      final a = await client.get(Uri.parse(u), why: why, cancelled: _off.future);
      if (a.status != 200) continue; // the picture was taken away meanwhile
      await shelf.put(u, a.bytes);
      bytes += a.bytes.length;
      done++;
      tell(Part.photos, bytes, bytes * urls.length ~/ done);
    }
    return bytes > 0;
  }

  Future<bool> _times(String to) async {
    final shape = _shape, box = shape.bounds();
    if (box == null) return false;
    final feeds = await feedsIn(client, box, why: why);
    final files = <String>[];
    var done = 0;
    final all = feeds.fold(0, (a, f) => a + (f.size > 0 ? f.size : 2000000));
    for (final f in feeds) {
      _check();
      await calm?.call();
      final to = File(_path('times.part/${f.id}.zip'));
      if (!await to.exists()) {
        final a = await client.get(f.at, why: why, cancelled: _off.future, limit: const Duration(minutes: 5));
        if (a.status != 200) {
          Log.say('times', '${f.id} ${a.status}');
          continue;
        }
        await Folder.write(to, a.bytes);
      }
      done += await to.length();
      files.add(to.path);
      tell(Part.times, done, all > done ? all : done);
    }
    if (files.isEmpty) return false;
    final bad = await makeTimes(files: files, shapes: _rings(shape), to: to);
    return bad.length < files.length;
  }
}

/// No region loads more satellite pictures than this: a country gets them from further away.
const mostPictures = 6000;

/// So many known places of a region get their story and picture.
const mostStories = 400;

int satelliteDepth(YfShape s) {
  for (var z = 14; z > 8; z--) {
    if (s.count(lowest: 6, deepest: z) <= mostPictures) return z;
  }
  return 8;
}

/// `routes.list`: name, where it begins and how long it is, for each file of 5 by 5 degrees.
List<YfPart> routeFiles(Object? json) => [
  for (final f in (json! as Map)['files'] as List)
    YfPart(name: '${(f as List)[0]}', from: (f[1] as num).toInt(), size: (f[2] as num).toInt()),
];

/// The list of the world's places. Every search in a new town needs it, so it stays open.
Future<YfWorldPlaces> worldPlaces(YfClient client, FarSet set, {Why why = Why.offline}) async {
  if (_list case (final String at, final YfWorldPlaces list) when at == '${set.list} ${set.size}') return list;
  var bytes = await broughtPlaces(set);
  if (bytes == null) {
    final a = await client.get(set.list!, why: why, keep: const Duration(days: 20));
    if (a.status != 200) throw AppFailure('far', w('The world files cannot be reached now.'));
    bytes = a.bytes;
  }
  final list = await YfWorldPlaces.read(bytes: bytes);
  _list = ('${set.list} ${set.size}', list);
  return list;
}

(String, YfWorldPlaces)? _list;

/// Which pieces of a far map lie in a shape. Loads the directories that are needed first.
Future<YfPieces> piecesOf(FarPlanet far, YfShape shape, int deepest, {void Function()? check}) async {
  while (true) {
    check?.call();
    final s = await yfPieces(planet: far.planet, shape: shape, deepest: deepest);
    if (s.pieces != null) return s.pieces!;
    await far.bring(s.need);
  }
}

/// What the map of a shape weighs. The directories around stay known, so the next answer is there at once.
Future<int> mapBytes(FarPlanet far, YfShape shape, int deepest) async {
  while (true) {
    final s = await yfMapSize(planet: far.planet, shape: shape, deepest: deepest);
    if (s.done) return s.bytes;
    await far.bring(s.need);
  }
}

FarPlanet? _heights;

/// The heights of the world as a far map file.
Future<FarPlanet> heightsPlanet(YfClient client, {Why why = Why.offline}) async {
  final old = _heights;
  if (old != null && old.file.client == client) return old;
  final a = await client.get(heightsFile, why: why, range: const Range(0, 0));
  final size = int.tryParse((a.headers['content-range'] ?? '').split('/').last) ?? 0;
  if (a.status != 206 || size == 0) throw AppFailure('far', w('The heights cannot be reached now.'));
  final set = FarSet(part: size, size: size, parts: [heightsFile], id: 'heights-$size');
  return _heights = await FarPlanet.open(client, set, why: why, name: 'heights');
}
