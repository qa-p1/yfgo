import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/stop.dart';
import '../core/bridge/api/tiles.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/sure.dart';
import '../core/words/words.dart';

/// Where the app finds out which world files are the newest. This address never changes.
final worldAddress = Uri.parse('https://github.com/qa-p1/yfgo/releases/download/world/world.json');

/// One large file that lies on the server in parts, as `world.json` says it.
class FarSet {
  const FarSet({
    required this.part,
    required this.size,
    required this.parts,
    this.sums = const [],
    this.id = '',
    this.list,
  });

  factory FarSet.fromJson(Map<String, Object?> j) => FarSet(
    part: (j['part']! as num).toInt(),
    size: (j['size']! as num).toInt(),
    parts: [for (final p in j['parts']! as List) Uri.parse('$p')],
    sums: [for (final p in j['sums'] as List? ?? const []) Uri.parse('$p')],
    id: '${j['id'] ?? ''}',
    list: j['list'] == null ? null : Uri.parse('${j['list']}'),
  );

  /// A single file of which nobody said how long it is.
  factory FarSet.one(Uri at) => FarSet(part: 1 << 52, size: 1 << 52, parts: [at]);

  /// Bytes of each part, only the last one is shorter.
  final int part;
  final int size;
  final List<Uri> parts;

  /// Checksums of the pieces, one list for each part.
  final List<Uri> sums;

  /// Names the exact file.
  final String id;

  /// What is in it, for routes and places.
  final Uri? list;
}

/// `world.json`: the newest map, routes and places of the world.
class WorldList {
  const WorldList({required this.made, required this.map, this.routes, this.places, this.limits, this.text = ''});

  factory WorldList.fromJson(Map<String, Object?> j, {String text = ''}) {
    if ((j['v'] as num?)?.toInt() != 1)
      throw AppFailure('new', w('This map is from a newer yfgo. Update the app first.'));
    final s = (j['sets']! as Map).cast<String, Object?>();
    FarSet? of(String n) => s[n] is Map ? FarSet.fromJson((s[n]! as Map).cast<String, Object?>()) : null;
    return WorldList(
      made: _day('${j['made']}'),
      map: of('map')!,
      routes: of('routes'),
      places: of('places'),
      limits: of('limits'),
      text: text,
    );
  }

  static DateTime _day(String t) {
    final d = DateTime.parse(t);
    return DateTime.utc(d.year, d.month, d.day);
  }

  final DateTime made;
  final FarSet map;
  final FarSet? routes, places, limits;

  /// As it came, to keep it for the next start.
  final String text;
}

/// The list of the world files, asked for once a day. Without a connection the last one is used.
final worldListProvider = FutureProvider<WorldList>((ref) async {
  // For trying other world files: `YFGO_WORLD` is a list on this device.
  final own = Platform.environment['YFGO_WORLD'];
  if (own != null && own.isNotEmpty) return readWorldList(await File(own).readAsString());
  final a = await ref.watch(clientProvider).get(worldAddress, why: Why.map, keep: const Duration(days: 1));
  if (a.status != 200) throw AppFailure('far', w('The list of maps cannot be reached now.'));
  return WorldList.fromJson((a.json! as Map).cast<String, Object?>(), text: a.text);
});

/// Bytes of the parts of a far file. GitHub leads each part to an address that holds for some minutes: it is kept until it
/// runs out, so that a piece costs one question and not two. Ranges that lie side by side go in one request.
class FarFile {
  FarFile(this.client, this.set, {this.why = Why.map});
  final YfClient client;
  final FarSet set;
  final Why why;

  /// Ranges less than this apart are asked for together.
  static const near = 48 << 10, most = 4 << 20;

  /// What is smaller comes in whole once it was asked for.
  static const small = 400 << 10;

  /// For one part of the world files: where it is now, and until when. Shared by all who read them.
  static final Map<Uri, (Uri, int)> _now = {};
  static final Map<Uri, Future<Uri>> _asking = {};
  static void forget() => _now.clear();

  final List<_Wish> _wishes = [];
  bool _soon = false;

  /// The bytes from [from] up to [to], without [to]. [cancelled] only stops when nobody else waits for them.
  /// With [short] the file may end before [to].
  Future<Uint8List> read(
    int from,
    int to, {
    Future<void>? cancelled,
    Duration limit = const Duration(seconds: 25),
    bool short = false,
  }) {
    if (short) return _part(set.parts.first, from, to, limit, Completer<void>().future, short: true);
    final w = _Wish(from, to, limit);
    cancelled?.then((_) {
      w.gone = true;
      w.whole?.leave();
    });
    _wishes.add(w);
    if (!_soon) {
      _soon = true;
      // The map asks for many pieces in one go: a few milliseconds bring them together.
      Timer(const Duration(milliseconds: 4), _go);
    }
    return w.done.future;
  }

  void _go() {
    _soon = false;
    final l = _wishes.where((w) {
      if (w.gone) w.fail(AppFailure('stopped', ''));
      return !w.gone;
    }).toList()..sort((a, b) => a.from.compareTo(b.from));
    _wishes.clear();
    for (var i = 0; i < l.length;) {
      final group = [l[i]];
      var end = l[i].to;
      // A large one is for itself: whoever cuts a file into bites wants them side by side.
      for (
        i++;
        end - group.first.from < small && i < l.length && l[i].from - end < near && l[i].to - group.first.from < most;
        i++
      ) {
        group.add(l[i]);
        if (l[i].to > end) end = l[i].to;
      }
      _Whole(group).run(this, group.first.from, end);
    }
  }

  Future<Uint8List> _load(int from, int to, Duration limit, Future<void> cancelled) async {
    if (from < 0 || to > set.size || from >= to) throw AppFailure('far', w('The world files have changed.'));
    final out = BytesBuilder(copy: false);
    for (var a = from; a < to;) {
      final n = a ~/ set.part, start = n * set.part;
      final end = to < start + set.part ? to : start + set.part;
      out.add(await _part(set.parts[n], a - start, end - start, limit, cancelled));
      a = end;
    }
    return out.takeBytes();
  }

  Future<Uint8List> _part(
    Uri part,
    int from,
    int to,
    Duration limit,
    Future<void> cancelled, {
    bool short = false,
  }) async {
    for (var round = 0; ; round++) {
      final at = await _where(part, limit);
      final a = await client.get(
        at,
        why: why,
        range: Range(from, to - 1),
        limit: limit,
        cancelled: cancelled,
        finish: to - from < small,
      );
      if ((a.status == 206 || a.status == 200) && a.bytes.length == to - from) return a.bytes;
      if (short && a.status == 206) return a.bytes;
      // A server that does not know ranges gives everything.
      if (a.status == 200 && a.bytes.length > to - from) return Uint8List.sublistView(a.bytes, from, to);
      _now.remove(part);
      if (round > 0 || a.status == 404) {
        Log.warn('far', '${part.pathSegments.last} ${a.status} ${a.bytes.length}');
        throw AppFailure('far', w('The world files cannot be reached now.'));
      }
    }
  }

  /// Finds out already now where a part lies, because it will be needed after the bytes that are on their way.
  void soon(int part) {
    if (part < set.parts.length) _where(set.parts[part], const Duration(seconds: 25)).ignore();
  }

  Future<Uri> _where(Uri part, Duration limit) async {
    final n = _now[part];
    if (n != null && n.$2 > Clock.unix) return n.$1;
    return _asking[part] ??=
        () async {
          final a = await client.get(part, why: why, range: const Range(0, 0), follow: false, limit: limit);
          final to = a.headers['location'];
          if (a.status == 200 || a.status == 206) {
            _now[part] = (part, Clock.unix + 3600); // it leads nowhere: this is the place
            return part;
          }
          if (to == null) throw AppFailure('far', w('The world files cannot be reached now.'));
          final u = part.resolve(to);
          _now[part] = (u, Clock.unix + holds(u));
          return u;
        }().whenComplete(() {
          _asking.remove(part);
        });
  }

  /// For how many seconds a signed address may be used, with a margin.
  static int holds(Uri u) {
    final q = u.queryParameters;
    final amz = int.tryParse(q['X-Amz-Expires'] ?? '');
    if (amz != null) return amz > 120 ? amz - 60 : amz ~/ 2;
    final se = DateTime.tryParse(q['se'] ?? '');
    if (se != null) {
      final n = se.millisecondsSinceEpoch ~/ 1000 - Clock.unix - 60;
      return n < 5 ? 5 : n;
    }
    return 240;
  }
}

class _Wish {
  _Wish(this.from, this.to, this.limit);
  final int from, to;
  final Duration limit;
  final done = Completer<Uint8List>();
  _Whole? whole;
  bool gone = false;
  void fail(Object e) => done.isCompleted ? null : done.completeError(e);
}

/// One request for some wishes that lie side by side.
class _Whole {
  _Whole(this.wishes) {
    for (final w in wishes) {
      w.whole = this;
    }
  }
  final List<_Wish> wishes;
  final _stop = Completer<void>();

  void leave() {
    if (wishes.every((w) => w.gone) && !_stop.isCompleted) _stop.complete();
  }

  Future<void> run(FarFile f, int from, int to) async {
    try {
      final b = await f._load(from, to, wishes.map((w) => w.limit).reduce((a, b) => a > b ? a : b), _stop.future);
      for (final w in wishes) {
        w.done.complete(Uint8List.sublistView(b, w.from - from, w.to - from));
      }
    } on Object catch (e) {
      for (final w in wishes) {
        w.fail(AppFailure.of(e));
      }
    }
  }
}

/// What the app brings along about the planet map of `assets/world.json`: its first directories, and for each other one in which part
/// of the world files the pieces are that it lists. Made by `tool/world_start.py`.
class FarStart {
  const FarStart(this.id, this.known, this.parts);

  factory FarStart.read(ByteData b) {
    final n = b.getUint32(0, Endian.little), parts = <int, int>{};
    for (var i = 4 + n; i + 10 <= b.lengthInBytes; i += 10) {
      parts[b.getUint32(i, Endian.little) + b.getUint32(i + 4, Endian.little) * 0x100000000] = b.getUint16(
        i + 8,
        Endian.little,
      );
    }
    // The name of the planet file comes first, after how long it is.
    final known = Uint8List.sublistView(b, 4, 4 + n);
    return FarStart(utf8.decode(Uint8List.sublistView(known, 1, 1 + known[0])), known, parts);
  }

  /// Which planet file it is of.
  final String id;

  /// As `YfPlanet.load` takes it.
  final Uint8List known;

  /// By where the directory begins in the file.
  final Map<int, int> parts;
}

/// The planet map as the app knows it: its directories stay on the device for the next start.
class FarPlanet {
  FarPlanet(this.file, this.planet, [this.name = 'planet', this._parts = const {}]);
  final Map<int, int> _parts;
  final String name;
  final FarFile file;
  final YfPlanet planet;
  Timer? _keep;

  static Future<FarPlanet> open(
    YfClient client,
    FarSet set, {
    Why why = Why.map,
    String name = 'planet',
    FarStart? start,
  }) async {
    final f = Folder.file('world/$name');
    YfPlanet? p;
    try {
      if (await f.exists()) p = await YfPlanet.load(id: set.id, saved: await f.readAsBytes());
    } on Object catch (e) {
      Log.warn('far', e);
    }
    if (start != null && !await _begun(p)) p = await YfPlanet.load(id: set.id, saved: start.known);
    return FarPlanet(FarFile(client, set, why: why), p ?? YfPlanet(), name, start?.parts ?? const {});
  }

  /// Whether it knows its first directories.
  static Future<bool> _begun(YfPlanet? p) async => p != null && (await p.piece(z: 0, x: 0, y: 0)).done;

  final Map<int, Future<void>> _coming = {};

  /// Loads what a question about the planet needs first. Many pieces need the same directory: it comes once.
  Future<void> bring(List<YfRange> need) => Future.wait([
    for (final r in need)
      _coming[r.from] ??= file.read(r.from, r.to).then((b) => planet.give(from: r.from, bytes: b)).whenComplete(() {
        _coming.remove(r.from);
      }),
  ]).then((_) => _soon());

  void _soon() {
    _keep?.cancel();
    _keep = Timer(const Duration(seconds: 8), save);
  }

  Future<void> save() async {
    _keep?.cancel();
    try {
      await Folder.write(Folder.file('world/$name'), await planet.save(id: file.set.id));
    } on Object catch (e) {
      Log.warn('far', e);
    }
  }

  void close() {
    if (_keep?.isActive ?? false) unawaited(save());
  }

  /// The bytes of one piece, unpacked. Null: the map has nothing there.
  Future<Uint8List?> piece(int z, int x, int y, {Future<void>? cancelled}) async {
    for (var round = 0; round < 6; round++) {
      final s = await planet.piece(z: z, x: x, y: y);
      if (s.done) {
        final at = s.at;
        if (at == null) return null;
        return planet.unpack(bytes: await file.read(at.from, at.to, cancelled: cancelled));
      }
      // The piece itself comes right after its directory. The way to it is looked up meanwhile.
      for (final r in s.need) {
        if (_parts[r.from] case final int part) file.soon(part);
      }
      await bring(s.need);
    }
    throw AppFailure('far', w('The world files cannot be reached now.'));
  }
}

/// The planet of the newest list, for what is saved and measured. Whoever loads a map to keep waits for that list.
final farPlanetProvider = FutureProvider<FarPlanet>((ref) async {
  final list = await ref.watch(worldListProvider.future);
  return ref.read(worldNowProvider).open(list.map);
});

/// The list of the places in the world files, when it is the one that came with the app: half a megabyte that the first search in a new
/// town need not wait for.
Future<Uint8List?> broughtPlaces(FarSet places) async {
  try {
    final own = (await WorldNow._brought()).places;
    if (own?.list != places.list || WorldNow.testList != null) return null;
    return Uint8List.sublistView(await rootBundle.load('assets/world.places'));
  } on Object catch (e) {
    Log.warn('far', e);
    return null;
  }
}

/// The world files as far as this device knows them now. Who looks at the map or searches never waits for the newest list.
final worldNowProvider = Provider<WorldNow>((ref) {
  final n = WorldNow(ref);
  ref.onDispose(n.close);
  return n;
});

class WorldNow {
  WorldNow(this._ref) {
    _ref.listen(worldListProvider, (_, l) => l.hasValue ? _take(l.requireValue) : null);
    _newest();
  }
  final Ref _ref;
  Future<WorldList>? _list;
  final Map<String, Future<FarPlanet>> _open = {};
  final List<FarPlanet> _planets = [];
  bool _gone = false;
  int _asked = 0;

  /// World files stay on the server for about two months. A list that is older than this may lead nowhere.
  static const holds = Duration(days: 45);

  static File get _kept => Folder.file('world/list.json');

  /// In place of the list that comes with the app, for tests with a world of their own.
  static String? testList;
  static Future<WorldList> _brought() async =>
      readWorldList(testList ?? await rootBundle.loadString('assets/world.json'));

  /// The list from last time, or the one that came with the app: what is newer.
  Future<WorldList> list() => _list ??= _first();

  Future<WorldList> _first() async {
    var l = await _brought();
    try {
      if (await _kept.exists()) {
        final k = readWorldList(await _kept.readAsString());
        if (!k.made.isBefore(l.made)) l = k;
      }
    } on Object catch (e) {
      Log.warn('far', e);
    }
    if (Clock.now().difference(l.made) < holds) return l;
    return _ref
        .sure(worldListProvider.future)
        .timeout(const Duration(seconds: 4), onTimeout: () => l)
        .catchError((Object _) => l);
  }

  void _newest() =>
      _ref.sure(worldListProvider.future).then(_take).catchError((Object e) => Log.say('far', '$e')).ignore();

  void _take(WorldList l) {
    _list = Future.value(l);
    final text = l.text;
    if (text.isNotEmpty) unawaited(Folder.write(_kept, utf8.encode(text)).catchError((Object e) => Log.warn('far', e)));
  }

  /// The planet that the map on the screen reads.
  Future<FarPlanet> planet() async {
    // A list that could not be had is asked for again while somebody looks at the map.
    if (_ref.read(worldListProvider).hasError && Clock.unix - _asked > 30) {
      _asked = Clock.unix;
      _ref.invalidate(worldListProvider);
      _newest();
    }
    return open((await list()).map);
  }

  /// Whoever asks for the same file gets the same planet, with all the directories that it knows.
  Future<FarPlanet> open(FarSet set) => _open['${set.id} ${set.size} ${set.parts.firstOrNull}'] ??= () async {
    FarStart? start;
    try {
      final own = (await _brought()).map;
      if (testList == null && own.id == set.id && own.size == set.size)
        start = FarStart.read(await rootBundle.load('assets/world.start'));
    } on Object catch (e) {
      Log.warn('far', e); // the server has it too
    }
    final p = await FarPlanet.open(_ref.read(clientProvider), set, start: start);
    _gone ? p.close() : _planets.add(p);
    return p;
  }();

  void close() {
    _gone = true;
    for (final p in _planets) {
      p.close();
    }
  }
}

/// For tests and tools: reads a list that is there already.
WorldList readWorldList(String text) =>
    WorldList.fromJson((jsonDecode(text) as Map).cast<String, Object?>(), text: text);
