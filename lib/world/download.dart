import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import 'far.dart';
import 'maker.dart';
import 'online.dart';
import 'regions.dart';

export 'maker.dart' show Wish;

enum LoadStage {
  /// Another one goes first.
  waits,
  runs,

  /// The person stopped it.
  paused,

  /// It goes on by itself when there is a connection, or Wi-Fi when only that is allowed.
  line,

  /// Something that needs the person: no room, a broken file.
  failed,
}

/// One region on its way to the device.
class Loading {
  const Loading(
    this.wish, {
    this.stage = LoadStage.waits,
    this.part,
    this.done = 0,
    this.all = 0,
    this.why,
    this.speed = 0,
  });
  final Wish wish;
  final LoadStage stage;

  /// The part that comes now, and how far it is.
  final Part? part;
  final int done, all;
  final AppFailure? why;

  /// Bytes a second.
  final double speed;

  double get share => all <= 0 ? 0 : (done / all).clamp(0, 1).toDouble();

  /// Seconds that this part still takes, null while nobody knows.
  int? get left => speed < 1000 || all <= done ? null : ((all - done) / speed).round();

  Loading copy({LoadStage? stage, Part? part, int? done, int? all, AppFailure? why, double? speed}) => Loading(
    wish,
    stage: stage ?? this.stage,
    part: part ?? this.part,
    done: done ?? this.done,
    all: all ?? this.all,
    why: why,
    speed: speed ?? this.speed,
  );
}

/// All downloads, in the order in which they come. One region at a time, two requests at a time.
final downloadsProvider = NotifierProvider<Downloads, List<Loading>>(Downloads.new);

class Downloads extends Notifier<List<Loading>> {
  RegionMaker? _now;
  bool _busy = false;
  Timer? _again;
  int _tries = 0;

  @override
  List<Loading> build() {
    ref.listen(mayLoadProvider, (was, now) => now ? _go() : _hold());
    ref.onDispose(() {
      _again?.cancel();
      _now?.stop();
    });
    _find();
    return const [];
  }

  List<Directory> get _roots => [
    Folder.folder('regions'),
    for (final m in ref.read(settingsProvider.notifier).get(regionFolders)) Directory(m),
  ];

  /// Downloads that were not finished when the app was closed.
  Future<void> _find() async {
    final l = <Loading>[];
    for (final root in _roots) {
      if (!await root.exists()) continue;
      await for (final d in root.list()) {
        final f = File('${d.path}/wish.json');
        if (d is! Directory || !await f.exists()) continue;
        try {
          final j = (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>();
          l.add(Loading(Wish.fromJson(root, j), stage: j['paused'] == true ? LoadStage.paused : LoadStage.waits));
        } on Object catch (e) {
          Log.warn('offline', e);
        }
      }
    }
    if (!ref.mounted) return;
    final have = {for (final s in state) s.wish.id};
    state = [
      ...state,
      for (final s in l)
        if (!have.contains(s.wish.id)) s,
    ];
    _go();
  }

  Loading? of(String id) => state.where((l) => l.wish.id == id).firstOrNull;

  /// Begins a download. The same region again takes the new wish.
  Future<void> start(Wish wish) async {
    await wish.folder.create(recursive: true);
    await wish.save();
    if (_now?.wish.id == wish.id) _now!.stop();
    // What a person asks for goes before what yfgo wants by itself.
    final others = state.where((l) => l.wish.id != wish.id).toList();
    final at = wish.auto ? others.length : others.indexWhere((l) => l.wish.auto);
    others.insert(at < 0 ? others.length : at, Loading(wish));
    state = others;
    if (!wish.auto && (_now?.wish.auto ?? false)) _now!.stop();
    _tries = 0;
    _go();
  }

  void pause(String id) {
    _set(id, (l) => l.copy(stage: LoadStage.paused));
    _write(id, true);
    if (_now?.wish.id == id) _now!.stop();
  }

  void goOn(String id) {
    _set(id, (l) => l.copy(stage: LoadStage.waits));
    _write(id, false);
    _tries = 0;
    _go();
  }

  Future<void> _write(String id, bool paused) async {
    final w = of(id)?.wish;
    if (w == null) return;
    try {
      await Folder.write(w.file, utf8.encode(jsonEncode({...w.toJson(), 'paused': paused})));
    } on Object catch (e) {
      Log.warn('offline', e);
    }
  }

  /// Ends it and removes what was loaded for it. A region that was there before stays as it was.
  Future<void> cancel(String id) async {
    final l = of(id);
    if (l == null) return;
    state = [
      for (final s in state)
        if (s.wish.id != id) s,
    ];
    if (_now?.wish.id == id) {
      _now!.stop();
      while (_now?.wish.id == id) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }
    final f = l.wish.folder;
    try {
      if (await File('${f.path}/region.json').exists()) {
        await Folder.remove(l.wish.file);
        final r = ref.read(regionsProvider).where((r) => r.id == id).firstOrNull;
        if (r != null) await RegionMaker.tidy(r);
      } else if (await f.exists()) {
        await f.delete(recursive: true);
      }
    } on Object catch (e) {
      Log.warn('offline', e);
    }
    _go();
  }

  void _set(String id, Loading Function(Loading) f) {
    if (!ref.mounted) return;
    state = [for (final l in state) l.wish.id == id ? f(l) : l];
  }

  /// The connection went, or only mobile data is left.
  void _hold() {
    _now?.stop();
    state = [
      for (final l in state)
        l.stage == LoadStage.runs || l.stage == LoadStage.waits ? l.copy(stage: LoadStage.line) : l,
    ];
  }

  Future<void> _go() async {
    if (_busy || !ref.mounted) return;
    if (!ref.read(mayLoadProvider)) return _hold();
    _again?.cancel();
    state = [for (final l in state) l.stage == LoadStage.line ? l.copy(stage: LoadStage.waits) : l];
    final next = state.where((l) => l.stage == LoadStage.waits).firstOrNull;
    if (next == null) return;
    // The night work of the system may be at it in another engine: two must not write the same files.
    if (await _others()) {
      _again = Timer(const Duration(seconds: 45), _go);
      return;
    }
    if (_busy || !ref.mounted) return;
    _busy = true;
    final wish = next.wish, id = wish.id;
    _set(id, (l) => l.copy(stage: LoadStage.runs));
    AppFailure? why;
    final clock = Stopwatch()..start();
    var last = 0, lastAt = 0, begun = 0;
    Part? of;
    var speed = 0.0;
    await _say();
    final beat = Timer.periodic(const Duration(seconds: 25), (_) => _say());
    try {
      final client = ref.read(clientProvider);
      final world = await ref.sure(worldListProvider.future);
      final maker = _now = RegionMaker(
        client: client,
        wish: wish,
        world: world,
        planet: () => ref.sure(farPlanetProvider.future),
        others: ref.read(regionsProvider),
        calm: () => _calm(wish.auto),
        tell: (part, done, all) {
          final t = clock.elapsedMilliseconds;
          if (part != of) {
            of = part;
            begun = done;
            last = 0;
            lastAt = t;
          } else if (t - last < 200 && done < all) {
            return;
          }
          last = t;
          if (t - lastAt > 800) speed = (done - begun) * 1000 / (t - lastAt);
          _set(id, (l) => l.stage == LoadStage.runs ? l.copy(part: part, done: done, all: all, speed: speed) : l);
        },
      );
      // Stopped or removed while the list was coming.
      if (this.of(id)?.stage != LoadStage.runs) throw AppFailure('stopped', w('Stopped.'));
      final now = ref.read(regionsProvider).where((r) => r.id == id).firstOrNull;
      await maker.run(now, (r) async {
        if (ref.mounted) await ref.read(regionsProvider.notifier).again();
      });
      _tries = 0;
      if (ref.mounted) {
        state = [
          for (final l in state)
            if (l.wish.id != id) l,
        ];
      }
    } on Object catch (e) {
      why = AppFailure.of(e);
      if (!why.stopped) Log.warn('offline', '${why.code} $e');
    } finally {
      beat.cancel();
      Folder.remove(_mark).ignore();
      _now = null;
      _busy = false;
    }
    if (!ref.mounted) return;
    if (why != null) {
      if (why.stopped) {
        _set(id, (l) => l.stage == LoadStage.runs ? l.copy(stage: LoadStage.waits) : l);
      } else if (const {'net', 'slow', 'far'}.contains(why.code)) {
        // It goes on by itself: soon, then less and less often.
        _set(id, (l) => l.copy(stage: LoadStage.line, why: why));
        if (ref.read(worldListProvider).hasError) ref.invalidate(worldListProvider);
        _again = Timer(Duration(seconds: const [3, 8, 20, 60, 180, 600][_tries.clamp(0, 5)]), _go);
        _tries++;
        return;
      } else if (why is OnlyOffline) {
        return _hold();
      } else {
        _set(id, (l) => l.copy(stage: LoadStage.failed, why: why));
      }
    }
    unawaited(Future.microtask(_go));
  }

  static final _me = '$pid-${DateTime.now().microsecondsSinceEpoch}';
  static File get _mark => Folder.file('world/busy');

  /// Whether another engine of yfgo is loading maps now. It says so at least every half minute.
  Future<bool> _others() async {
    try {
      if (!await _mark.exists()) return false;
      final who = await _mark.readAsString(), age = DateTime.now().difference(await _mark.lastModified());
      return who != _me && age.inSeconds.abs() < 60;
    } on Object {
      return false;
    }
  }

  Future<void> _say() async {
    try {
      await _mark.parent.create(recursive: true);
      await _mark.writeAsString(_me);
    } on Object catch (e) {
      Log.warn('offline', e);
    }
  }

  /// The map on the screen goes first. What yfgo loads by itself also rests a little after each request.
  Future<void> _calm(bool auto) async {
    final open = ref.read(onlinePiecesProvider).open;
    for (var i = 0; i < 200 && open.value > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (auto) await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  // Changes of regions that are there.

  /// Removes a region with all its files. Regions that shared pieces with it get them first.
  Future<void> remove(Region r) async {
    for (final o in [...ref.read(regionsProvider)]) {
      if (o.uses.contains(r.id) && o.parts.containsKey(Part.map)) await own(o);
    }
    try {
      await File('${r.folder.path}/region.json').delete();
    } on Object catch (e) {
      Log.warn('offline', e);
    }
    await ref.read(regionsProvider.notifier).again();
    try {
      await r.folder.delete(recursive: true);
    } on Object catch (e) {
      Log.warn('offline', e); // on Windows the open files go when the app starts again
    }
  }

  /// Gives a region all pieces of its map, also those that lie in others now.
  Future<Region> own(Region r) async {
    if (r.uses.isEmpty) return r;
    final maps = [
      r.file(Part.map),
      for (final o in ref.read(regionsProvider))
        if (r.uses.contains(o.id) && o.parts.containsKey(Part.map)) o.file(Part.map),
    ];
    final name = '${Clock.unix}-${Region.usualName(Part.map)}', to = '${r.folder.path}/$name';
    await yfJoinMaps(
      maps: maps,
      shape: YfShape.fromJson(text: r.shape),
      to: to,
      stop: YfStop(),
    );
    final n = r.copy(
      uses: const [],
      names: {...r.names, Part.map: name},
      parts: {...r.parts, Part.map: await File(to).length()},
    );
    await n.save();
    await ref.read(regionsProvider.notifier).again();
    await RegionMaker.tidy(n);
    return n;
  }

  /// Moves a region to another folder: a memory card, a disk. The old one stays until the new one is whole.
  Future<void> move(Region r, Directory to, void Function(double) tell) async {
    if (r.folder.parent.path == to.path) return;
    for (final o in [...ref.read(regionsProvider)]) {
      if (o.uses.contains(r.id) && o.parts.containsKey(Part.map)) await own(o);
    }
    final whole = await own(r), folder = Directory('${to.path}/${r.id}');
    await folder.create(recursive: true);
    try {
      var done = 0;
      for (final p in whole.parts.keys) {
        final from = File(whole.file(p)), out = File('${folder.path}/${from.path.split('/').last}').openWrite();
        try {
          await out.addStream(
            from.openRead().map((b) {
              tell((done += b.length) / math.max(1, whole.size));
              return b;
            }),
          );
          await out.flush();
        } finally {
          await out.close();
        }
      }
      await Folder.write(File('${folder.path}/region.json'), utf8.encode(jsonEncode(whole.toJson())));
    } on Object {
      // The card is full or gone: the region stays where it is.
      if (await folder.exists()) folder.delete(recursive: true).ignore();
      rethrow;
    }
    await File('${whole.folder.path}/region.json').delete();
    await ref.read(regionsProvider.notifier).again();
    try {
      await whole.folder.delete(recursive: true);
    } on Object catch (e) {
      Log.warn('offline', e);
    }
  }

  Future<void> rename(Region r, String name) async {
    await r.copy(name: name).save();
    await ref.read(regionsProvider.notifier).again();
  }
}

/// A new id for a region: words that every file system takes.
String newRegionId() => 'r${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
