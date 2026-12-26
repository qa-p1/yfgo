import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/about.dart';
import '../core/bridge/api/area.dart';
import '../core/bridge/api/pack.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/words/words.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/sure.dart';
import 'far.dart';
import 'feeds.dart';
import 'maker.dart';
import 'regions.dart';

/// Countries and states with their borders.
final landsProvider = FutureProvider<YfLands>((ref) async {
  final b = await rootBundle.load('assets/borders.zst');
  return YfLands.read(bytes: Uint8List.sublistView(b));
});

/// What is free on the disk that yfgo writes to. Null when the system does not say.
final roomProvider = FutureProvider.autoDispose<YfSpace?>((ref) {
  ref.watch(regionsProvider);
  return yfFreeSpace(folder: Folder.root.path);
});

/// How much a part is, and whether that is counted from the directory of the file or worked out from what is around.
class PartSize {
  const PartSize(this.bytes, {this.about = false});
  final int bytes;
  final bool about;
}

final sizesProvider = Provider<Sizes>(Sizes.new);

/// Says what an area weighs before it is loaded.
class Sizes {
  Sizes(this._ref);
  final Ref _ref;
  FarPlanet? _planet;
  YfWorldPlaces? _places;
  bool _bringing = false;

  /// The map of a shape at once, from what is known already. Null when something has to be loaded first: that happens behind
  /// this call, and [then] is called when it is there. Under a millisecond for a city, so it follows the finger.
  Future<int?> quick(YfShape shape, int deepest, void Function() then) async {
    final p = _planet;
    if (p == null) {
      if (!_bringing) {
        _bringing = true;
        _ref
            .read(farPlanetProvider.future)
            .then<void>((v) {
              _planet = v;
              _bringing = false;
              then();
            })
            .catchError((Object _) {
              _bringing = false;
            })
            .ignore();
      }
      return null;
    }
    final s = await yfMapSize(planet: p.planet, shape: shape, deepest: deepest);
    if (s.done) return s.bytes;
    if (!_bringing) {
      _bringing = true;
      p
          .bring(s.need)
          .then<void>((_) {
            _bringing = false;
            then();
          })
          .catchError((Object _) {
            _bringing = false;
          })
          .ignore();
    }
    return null;
  }

  Future<int> map(YfShape shape, int deepest) async {
    final p = await _ref.sure(farPlanetProvider.future);
    _planet = p;
    return mapBytes(p, shape, deepest);
  }

  /// All parts of a shape. A part that this place does not have, or that nobody can reach now, is missing. [tell] hears each
  /// number as soon as it is known.
  Future<Map<Part, PartSize>> all(
    YfShape shape,
    int deepest, {
    void Function(Map<Part, PartSize>)? tell,
    List<Region> others = const [],
  }) async {
    final out = <Part, PartSize>{};
    final client = _ref.read(clientProvider);
    Future<void> put(Part p, Future<PartSize?> Function() f) async {
      try {
        final s = await f();
        if (s != null && s.bytes > 0) out[p] = s;
        tell?.call(out);
      } on Object catch (e) {
        Log.say('sizes', '${p.name}: ${AppFailure.of(e).code}');
        if (p == Part.map) rethrow;
      }
    }

    late final int map;
    await put(Part.map, () async => PartSize(map = await this.map(shape, deepest)));
    final wide = _wider(shape);
    await Future.wait([
      put(Part.places, () async {
        final set = (await _ref.sure(worldListProvider.future)).places;
        if (set?.list == null) return PartSize(map ~/ 7, about: true);
        final l = _places ??= await worldPlaces(client, set!);
        // The squares of the world files are a quarter of a degree, larger than a small shape: then the map says more. Measured with
        // real regions, see docs/findings.md.
        final whole = await l.bytes(shape: shape) * 1.55 + map * 0.13;
        return PartSize(math.min(whole, map * 1.45).round(), about: true);
      }),
      // Streets for the ways have 10 km more around them. They weigh about an eighth of the map there: 9 to 17 percent in
      // Delhi, Berlin, Nairobi, Shimla and Kansas (docs/findings.md).
      put(Part.routes, () async => PartSize((await this.map(wide, deepest) * 0.13).round() + 60000, about: true)),
      put(Part.heights, () async => PartSize(await mapBytes(await heightsPlanet(client), shape, 12))),
      put(Part.satellite, () async {
        final n = shape.count(lowest: 6, deepest: satelliteDepth(shape));
        return PartSize(n * 21000, about: true);
      }),
      put(Part.stories, () async {
        final n = _known(await shape.km2());
        return PartSize(n * 2300, about: true);
      }),
      put(Part.photos, () async => PartSize(_known(await shape.km2()) * 62000, about: true)),
      put(Part.times, () async {
        final box = shape.bounds();
        if (box == null) return null;
        final l = await feedsIn(client, box);
        return l.isEmpty ? null : PartSize(l.length * 3000000, about: true);
      }),
    ]);
    return out;
  }

  /// How many places with a story are likely here.
  static int _known(double km2) => (20 + km2 * 0.6).clamp(20, mostStories).round();

  YfShape _wider(YfShape s) {
    final b = s.bounds();
    if (b == null) return s;
    // A circle of 10 km around each corner of its lines is the shape with its margin.
    final rings = s.rings();
    final points = rings.fold<int>(0, (a, r) => a + r.length);
    if (points > 400) return s;
    return YfShape.all(
      shapes: [
        s.toJson(),
        for (final r in rings) YfShape.band(line: [...r, r.first], metres: 10000, stops: const []).toJson(),
      ],
    );
  }
}

/// Sizes of whole countries and states: asked once a month, because the directory of a large country is some megabytes.
final landSizeProvider = FutureProvider.autoDispose.family<int, String>((ref, code) async {
  ref.keepAlive();
  final world = await ref.watch(worldListProvider.future), f = Folder.file('world/lands-${world.map.id}.json');
  var known = <String, Object?>{};
  try {
    if (await f.exists()) known = (jsonDecode(await f.readAsString()) as Map).cast();
  } on Object {
    known = {};
  }
  if (known[code] case final num n) return n.toInt();
  final shape = await (await ref.watch(landsProvider.future)).shape(code: code);
  if (shape == null) return 0;
  final n = await ref.watch(sizesProvider).map(shape, 15);
  final again = <String, Object?>{};
  try {
    if (await f.exists()) again.addAll((jsonDecode(await f.readAsString()) as Map).cast());
  } on Object {
    again.clear();
  }
  await Folder.write(f, utf8.encode(jsonEncode({...again, code: n})));
  return n;
});

/// The names of the countries in the person's language, by their two letters.
final landNamesProvider = FutureProvider<Map<String, String>>((ref) async {
  final l = await (await ref.watch(landsProvider.future)).list(language: Words.language);
  return {for (final x in l) x.code: x.name};
});
