import 'dart:convert';
import 'dart:io';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/search.dart';
import '../core/bridge/api/stop.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/lan.dart';
import '../core/words/words.dart';
import 'download.dart' show newRegionId;
import 'regions.dart';

/// Regions from hand to hand: over the same Wi-Fi, or as one file on a stick.

/// What the other device hears about a region first. The files have the usual names, whatever they are called here.
Future<Map<String, Object?>> handAbout(Region r) async => {
  'yfgo': 1,
  'region': {
    ...r.copy(names: const {}, uses: const [], auto: false).toJson(),
    'name': r.name.isEmpty ? w('My area') : r.name,
  },
  'files': {for (final p in r.parts.keys) Region.usualName(p): await File(r.file(p)).length()},
};

/// Starts giving. The region must hold all its pieces: `Downloads.own` does that first.
Future<LanGive> giveRegion(Region r, {String? host}) async =>
    LanGive.open(await handAbout(r), {for (final p in r.parts.keys) Region.usualName(p): File(r.file(p))}, host: host);

/// Reads what another device or a file says about its region, and refuses what is not one.
(Map<String, Object?>, Map<Part, int>) readAbout(Map<String, Object?> j) {
  final v = j['yfgo'], r = j['region'], f = j['files'];
  if (v is! int || r is! Map || f is! Map) throw AppFailure('broken', w('This is no map of yfgo.'));
  if (v > 1) throw AppFailure('new', w('This map is from a newer yfgo. Update the app first.'));
  final sizes = <Part, int>{};
  for (final p in Part.values) {
    final n = f[Region.usualName(p)];
    if (n is int && n > 0 && n < 1 << 42) sizes[p] = n;
  }
  if (!sizes.containsKey(Part.map)) throw AppFailure('broken', w('This is no map of yfgo.'));
  try {
    YfShape.fromJson(text: jsonEncode(r['shape']));
  } on Object {
    throw AppFailure('broken', w('This is no map of yfgo.'));
  }
  final name = '${r['name'] ?? ''}'.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').trim();
  return ({...r.cast<String, Object?>(), 'name': name.length > 80 ? name.substring(0, 80) : name}, sizes);
}

/// Takes a region from a device beside this one. Everything is looked through before it is used.
class Taking {
  Taking(this._from, this.root, this.about, this.sizes);
  final LanTake _from;
  final Directory root;
  final Map<String, Object?> about;
  final Map<Part, int> sizes;
  final _stop = YfStop();

  static Future<Taking> open(Uri link, Directory root) async {
    final from = LanTake(link);
    final (about, sizes) = readAbout(await from.about());
    return Taking(from, root, about, sizes);
  }

  String get name => '${about['name'] ?? ''}';
  int get size => sizes.values.fold(0, (a, b) => a + b);

  Future<Region> run(void Function(int done) tell) async {
    final folder = Directory('${root.path}/taken-${about['id'].hashCode.toUnsigned(32).toRadixString(36)}');
    var done = 0;
    for (final e in sizes.entries) {
      final n = Region.usualName(e.key);
      await _from.file(n, File('${folder.path}/$n'), e.value, (d) => tell(done + d));
      done += e.value;
    }
    return settle(folder, root, about, sizes, _stop);
  }

  void close() {
    _stop.stop();
    _from.close();
  }
}

/// Looks through the files of a region from somebody else, and puts it among the others.
Future<Region> settle(
  Directory folder,
  Directory root,
  Map<String, Object?> about,
  Map<Part, int> sizes,
  YfStop stop,
) async {
  String at(Part p) => '${folder.path}/${Region.usualName(p)}';
  final parts = {...sizes};
  try {
    await yfCheckMap(file: at(Part.map), stop: stop);
  } on YfError catch (e) {
    if (e.code == 'stopped') rethrow;
    await folder.delete(recursive: true);
    throw AppFailure('broken', w('This map is damaged. Ask for it once more.'));
  }
  for (final p in [Part.places]) {
    if (!parts.containsKey(p)) continue;
    try {
      await yfCheckIndex(file: at(p));
    } on YfError catch (e) {
      Log.warn('hand', e.text);
      parts.remove(p); // the map is good, only search is not
      await File(at(p)).delete();
    }
  }
  final id = newRegionId(), to = Directory('${root.path}/$id');
  await folder.rename(to.path);
  final r = Region.fromJson(to, {
    'id': id,
    'name': '${about['name'] ?? ''}',
    'shape': about['shape'],
    'made': about['made'] is int ? about['made'] : Clock.unix,
    'parts': {
      for (final e in parts.entries)
        e.key.name: {'size': e.value, 'version': ?((about['parts'] as Map?)?[e.key.name] as Map?)?['version']},
    },
  });
  await r.save();
  return r;
}

/// The end of the name of a region in one file.
const handEnd = 'yfmap';

/// Writes a region as one file: a line of JSON with what is in it, then the files one after the other. It is streamed, so a
/// country needs no memory.
Future<File> packRegion(Region r, {Directory? into}) async {
  final about = await handAbout(r);
  final to = File('${(into ?? Folder.folder('out')).path}/${_plain(r.name)}.$handEnd');
  final out = to.openWrite();
  try {
    out.write('${jsonEncode(about)}\n');
    for (final n in (about['files']! as Map).keys) {
      final p = r.parts.keys.firstWhere((p) => Region.usualName(p) == n);
      await out.addStream(File(r.file(p)).openRead());
    }
    await out.flush();
  } finally {
    await out.close();
  }
  return to;
}

String _plain(String name) {
  final n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
  return n.isEmpty || n.startsWith('.') ? 'map' : n.substring(0, n.length > 60 ? 60 : n.length);
}

/// Reads a region from one file.
Future<Region> unpackRegion(File from, Directory root) async {
  final f = await from.open();
  final folder = Directory('${root.path}/taken-${from.path.hashCode.toUnsigned(32).toRadixString(36)}');
  try {
    final head = await f.read(1 << 20), end = head.indexOf(10);
    if (end <= 0) throw AppFailure('broken', w('This is no map of yfgo.'));
    Object? j;
    try {
      j = jsonDecode(utf8.decode(head.sublist(0, end)));
    } on Object {
      j = null;
    }
    if (j is! Map) throw AppFailure('broken', w('This is no map of yfgo.'));
    final (about, sizes) = readAbout(j.cast<String, Object?>());
    var at = end + 1;
    final length = await f.length();
    // In the order in which they were written.
    for (final e in (j['files']! as Map).entries) {
      final n = e.value;
      if (n is! int || n < 0 || at + n > length)
        throw AppFailure('broken', w('This map is damaged. Ask for it once more.'));
      final p = sizes.keys.where((p) => Region.usualName(p) == e.key).firstOrNull;
      if (p != null) {
        final to = File('${folder.path}/${Region.usualName(p)}');
        await to.parent.create(recursive: true);
        final out = to.openWrite();
        await out.addStream(from.openRead(at, at + n));
        await out.close();
      }
      at += n;
    }
    return await settle(folder, root, about, sizes, YfStop());
  } on Object {
    if (await folder.exists()) await folder.delete(recursive: true);
    rethrow;
  } finally {
    await f.close();
  }
}
