import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/tiles.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/words/words.dart';

/// What a region can hold. Each part has its own size and date.
enum Part {
  map,
  routes,
  places,
  heights,
  satellite,
  stories,
  photos,
  times,

  /// Lanes, towns on signs, and limits of height, width, length and weight. It always comes with [routes].
  limits,
}

/// One saved region: a folder with `region.json`, as `docs/architecture.md` says.
class Region {
  const Region({
    required this.folder,
    required this.id,
    required this.name,
    required this.shape,
    required this.parts,
    this.made = 0,
    this.auto = false,
    this.versions = const {},
    this.names = const {},
    this.uses = const [],
  });

  factory Region.fromJson(Directory folder, Map<String, Object?> j) => Region(
    folder: folder,
    id: j['id']! as String,
    name: j['name'] as String? ?? '',
    shape: jsonEncode(j['shape'] ?? const {}),
    parts: {
      for (final e in ((j['parts'] as Map?) ?? const {}).entries)
        ?Part.values.asNameMap()[e.key]: (e.value as Map)['size'] as int? ?? 0,
    },
    versions: {
      for (final e in ((j['parts'] as Map?) ?? const {}).entries)
        if ((e.value as Map)['version'] is String) ?Part.values.asNameMap()[e.key]: '${(e.value as Map)['version']}',
    },
    names: {
      for (final e in ((j['parts'] as Map?) ?? const {}).entries)
        // A name with a path in it is from somebody who wants to write elsewhere.
        if ((e.value as Map)['file'] case final String n when RegExp(r'^[\w.-]+$').hasMatch(n))
          ?Part.values.asNameMap()[e.key]: n,
    },
    uses: [for (final u in j['uses'] as List? ?? const []) '$u'],
    made: j['made'] as int? ?? 0,
    auto: j['auto'] == true,
  );

  final Directory folder;
  final String id, name;

  /// JSON of `YfShape.fromJson`.
  final String shape;

  /// Bytes of each part that is there.
  final Map<Part, int> parts;

  /// When the data was made, Unix seconds.
  final int made;

  /// yfgo loaded it by itself: the area around you, or a trip.
  final bool auto;

  /// Which data each part was made from, so that an update knows what is new.
  final Map<Part, String> versions;

  /// The names of files that are not the usual ones: an update writes a new file beside the old one.
  final Map<Part, String> names;

  /// Other regions that have pieces of the map which this one shows too. Shared pieces are on the device once.
  final List<String> uses;

  int get size => parts.values.fold(0, (a, b) => a + b);

  /// Only the best known places of a square of the world files, not all of them: the beginning of a large city, see
  /// `area_online.dart`.
  bool get begun => auto && _begun.hasMatch(id);
  static final _begun = RegExp(r'^h\d+_\d+$');
  String file(Part p) => '${folder.path}/${names[p] ?? usualName(p)}';

  static String usualName(Part p) => switch (p) {
    Part.map => 'map.pmtiles',
    Part.routes => 'routes.rd5s',
    Part.places => 'places.yfs',
    Part.heights => 'heights.pmtiles',
    Part.satellite => 'satellite.pmtiles',
    Part.stories => 'stories.db',
    Part.photos => 'photos.db',
    Part.times => 'times.yft',
    Part.limits => 'limits.yfl',
  };

  Region copy({
    String? name,
    String? shape,
    Map<Part, int>? parts,
    int? made,
    bool? auto,
    Map<Part, String>? versions,
    Map<Part, String>? names,
    List<String>? uses,
  }) => Region(
    folder: folder,
    id: id,
    name: name ?? this.name,
    shape: shape ?? this.shape,
    parts: parts ?? this.parts,
    made: made ?? this.made,
    auto: auto ?? this.auto,
    versions: versions ?? this.versions,
    names: names ?? this.names,
    uses: uses ?? this.uses,
  );

  /// Writes `region.json`.
  Future<void> save() => Folder.write(File('${folder.path}/region.json'), utf8.encode(jsonEncode(toJson())));

  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'name': name,
    'shape': jsonDecode(shape),
    'parts': {
      for (final e in parts.entries) e.key.name: {'size': e.value, 'version': ?versions[e.key], 'file': ?names[e.key]},
    },
    if (uses.isNotEmpty) 'uses': uses,
    'made': made,
    'auto': auto,
  };
}

/// Other folders with regions, such as one on a memory card. `offline_page.dart` adds to it.
const regionFolders = Setting<List<String>>('world.folders', []);

/// All saved regions, newest data first.
final regionsProvider = NotifierProvider<Regions, List<Region>>(Regions.new);

class Regions extends Notifier<List<Region>> {
  static List<Region> _first = const [];

  /// Looks at the folders before the first frame.
  static Future<void> open() async => _first = await _read(Settings.early(regionFolders));

  static Future<List<Region>> _read(List<String> more) =>
      read([Folder.folder('regions'), for (final m in more) Directory(m)]);

  /// The regions in some folders, newest data first.
  static Future<List<Region>> read(List<Directory> roots) async {
    final out = <Region>[];
    for (final root in roots) {
      if (!await root.exists()) continue; // the card is not in the phone now
      await for (final d in root.list()) {
        final f = File('${d.path}/region.json');
        if (d is! Directory || !await f.exists()) continue;
        try {
          out.add(Region.fromJson(d, (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>()));
        } on Object catch (e) {
          Log.warn('regions', e);
        }
      }
    }
    return out..sort((a, b) => b.made.compareTo(a.made));
  }

  @override
  List<Region> build() => _first;

  Future<void> again() async => state = _first = await _read(ref.read(settingsProvider.notifier).get(regionFolders));
}

/// Small areas that were loaded by themselves because somebody searched or asked for a way where nothing is saved. They are
/// regions without a map, are not shown as such, and the oldest go: see `area_online.dart`.
final nearAreasProvider = NotifierProvider<NearAreas, List<Region>>(NearAreas.new);

class NearAreas extends Notifier<List<Region>> {
  /// When the folder was looked at for the first time. Before that nobody knows what is there.
  late Future<void> ready;

  @override
  List<Region> build() {
    ready = _read();
    return const [];
  }

  Future<void> _read() async {
    final l = await _all();
    if (ref.mounted && l.isNotEmpty) state = l;
  }

  Future<void> again() async => state = await _all();

  /// Of a square whose best known places came first, and then all of them, only the second is of use.
  static Future<List<Region>> _all() async {
    final l = await Regions.read([Folder.folder('near')]), ids = {for (final r in l) r.id};
    return [
      for (final r in l)
        if (!r.begun || !ids.contains('q${r.id.substring(1)}')) r,
    ];
  }
}

/// All saved regions as one map, one index and one net of streets. Made new when a region comes or goes.
class Engine {
  const Engine({this.tiles, this.index, this.roads, this.regions = const []});
  final YfTiles? tiles;

  /// Always there: without a region it is the small world of the app.
  final YfIndex? index;
  final YfRoads? roads;
  final List<Region> regions;

  static final Map<String, YfShape?> _shapes = {};

  /// Whether a saved region has this point, with all of this part of it.
  bool covers(Point at, [Part part = Part.places]) => regions.any((r) {
    if (!r.parts.containsKey(part) || part == Part.places && r.begun) return false;
    final s = _shapes.putIfAbsent(r.shape, () {
      try {
        return YfShape.fromJson(text: r.shape);
      } on Object {
        return null; // a region of somebody who wrote no shape
      }
    });
    return s == null || s.has(lon: at.$1, lat: at.$2);
  });
}

/// The small world inside the app: 60,000 known places and the map to zoom 6, as files.
Future<(String?, String?)> smallWorld() => _small[Folder.root.path] ??= _smallWorld();

/// Copied out of the app once in each run: the engine opens again with every region.
final Map<String, Future<(String?, String?)>> _small = {};

Future<(String?, String?)> _smallWorld() async {
  final to = Folder.folder('small');
  Future<String?> put(String name) async {
    final f = File('${to.path}/$name');
    try {
      final data = await rootBundle.load('assets/world-small/$name');
      if (!await f.exists() || await f.length() != data.lengthInBytes)
        await Folder.write(f, Uint8List.sublistView(data));
      return f.path;
    } on Object {
      return await f.exists() ? f.path : null;
    }
  }

  return (await put('world.pmtiles'), await put('world.yfs'));
}

final engineProvider = AsyncNotifierProvider<EngineNow, Engine>(EngineNow.new);

class EngineNow extends AsyncNotifier<Engine> {
  @override
  Future<Engine> build() async {
    final regions = [...ref.watch(regionsProvider), ...ref.watch(nearAreasProvider)];
    final (smallMap, smallIndex) = await smallWorld();
    List<String> files(Part p) => [
      for (final r in regions)
        if (r.parts.containsKey(p)) r.file(p),
    ];
    Future<T?> open<T>(Future<T> Function() f) async {
      try {
        return await f();
      } on Object catch (e) {
        Log.warn('engine', e); // one damaged region does not take the others along
        return null;
      }
    }

    final maps = [...files(Part.map), ?smallMap], indexes = [...files(Part.places), ?smallIndex];
    final tiles = maps.isEmpty ? null : await open(() => YfTiles.open(files: maps));
    final index = indexes.isEmpty ? null : await open(() => YfIndex.open(files: indexes));
    final roads = await open(() => YfRoads.open(files: files(Part.routes)));
    final limits = files(Part.limits);
    if (roads != null && (maps.isNotEmpty || limits.isNotEmpty)) {
      await open(() async {
        // Before the map, which takes them in.
        await roads.useLimits(files: limits);
        await roads.useMap(files: files(Part.map), language: Words.language);
        return true;
      });
    }
    return Engine(tiles: tiles, index: index, roads: roads, regions: regions);
  }
}
