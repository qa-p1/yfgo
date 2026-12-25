import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../core/yours.dart';

/// Everything that a person made in yfgo, in one zip: `about.json`, `settings.json`, one file for each table, the photos and
/// recorded ways as they are, and `places.geojson`, which every other map reads. With a word it is sealed with AES-256, and 7-Zip
/// and others open it with the same word.
class Backup {
  Backup(this._ref);
  final Ref _ref;

  /// Not in the file: what only this device needs, and what would make two devices look like one.
  static bool _stays(String setting) =>
      setting.startsWith('same.') || setting.startsWith('live.') || setting == 'diary.pin' || setting == 'intro.done';

  static const folders = ['photos', 'tickets', 'diary', 'tracks', 'road'];
  static const _tables = [
    Table.places,
    Table.lists,
    Table.trips,
    Table.days,
    Table.tracks,
    Table.visits,
    Table.vehicles,
    Table.fills,
    Table.alerts, //
    Table.learnt, Table.shapes, Table.tickets, Table.searches,
  ];

  Future<File> make({String word = ''}) async {
    final db = _ref.read(dbProvider), files = <String, Uint8List>{};
    Uint8List text(Object? x) => utf8.encode(const JsonEncoder.withIndent(' ').convert(x));
    files['about.json'] = text({'app': 'yfgo', 'version': 1, 'when': Clock.unix});
    final keys = word.isNotEmpty;
    files['settings.json'] = text({
      for (final MapEntry(:key, :value) in _ref.read(settingsProvider).entries)
        // Keys only go along when the file is sealed.
        if (!_stays(key) && (keys || !key.startsWith('keys.'))) key: value,
    });
    for (final t in _tables) {
      files['${t.name}.json'] = text([
        for (final r in await db.all(t))
          {'id': r.id, 'changed': r.changed, 'lon': ?r.lon, 'lat': ?r.lat, 'body': r.body},
      ]);
    }
    files['places.geojson'] = text({
      'type': 'FeatureCollection',
      'features': [
        for (final y in _ref.read(yourPlacesProvider))
          {
            'type': 'Feature',
            'geometry': {
              'type': 'Point',
              'coordinates': [y.spot.at.$1, y.spot.at.$2],
            },
            'properties': {
              'name': y.title,
              if (y.note.isNotEmpty) 'note': y.note,
              if (y.rating > 0) 'rating': y.rating,
            },
          },
      ],
    });
    final root = Folder.root.path, day = Clock.now(), to = File('${Folder.folder('out').path}/yfgo-${_day(day)}.zip');
    await _pack(files, root, to.path, word);
    return to;
  }

  static String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  static Future<void> _pack(Map<String, Uint8List> files, String root, String to, String word) => Isolate.run(() {
    final a = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      a.addFile(ArchiveFile.bytes(key, value));
    }
    for (final f in folders) {
      final d = Directory('$root/$f');
      if (!d.existsSync()) continue;
      for (final x in d.listSync(recursive: true).whereType<File>()) {
        a.addFile(
          ArchiveFile.bytes('$f/${x.path.substring(d.path.length + 1).replaceAll(r'\', '/')}', x.readAsBytesSync()),
        );
      }
    }
    File(to).writeAsBytesSync(ZipEncoder(password: word.isEmpty ? null : word).encodeBytes(a));
  });

  /// Whether a file asks for a word.
  static bool sealed(Uint8List zip) => zip.length > 8 && zip[0] == 0x50 && zip[1] == 0x4b && zip[6] & 1 == 1;

  /// Puts what is in the file to what is here. Of two versions of the same thing the newer one stays. Gives how many things came.
  Future<int> bring(Uint8List zip, {String word = ''}) async {
    final files = await _unpack(zip, word);
    if (files == null)
      throw AppFailure(
        'backup-word',
        word.isEmpty ? w('This file is sealed. Write its word.') : w('This is not the word of this file.'),
      );
    Object? read(String name) {
      final b = files[name];
      return b == null ? null : jsonDecode(utf8.decode(b));
    }

    final about = read('about.json');
    if (about is! Map || about['app'] != 'yfgo') throw AppFailure('backup', w('This is no backup of yfgo.'));
    if ((about['version'] as num) > 1)
      throw AppFailure('backup', w('This file is from a newer yfgo. Update this one first.'));
    final db = _ref.read(dbProvider);
    var n = 0;
    for (final t in _tables) {
      final l = read('${t.name}.json');
      if (l is! List) continue;
      for (final x in l) {
        if (x is! Map || x['id'] is! String || x['body'] is! Map) continue;
        final r = Row(
          x['id']! as String,
          (x['body']! as Map).cast<String, Object?>(),
          changed: (x['changed'] as num?)?.toInt() ?? 0,
          lon: (x['lon'] as num?)?.toDouble(),
          lat: (x['lat'] as num?)?.toDouble(),
        );
        if (await db.join(t, r)) n++;
      }
    }
    final s = read('settings.json');
    if (s is Map) {
      final set = _ref.read(settingsProvider.notifier);
      for (final MapEntry(:key, :value) in s.entries) {
        if (key is String && value != null && !_stays(key)) set.put(Setting<Object>(key, ''), value as Object);
      }
    }
    for (final MapEntry(:key, :value) in files.entries) {
      final p = key.split('/');
      // Only into the folders of a backup, and never out of them.
      if (p.length < 2 ||
          !folders.contains(p.first) ||
          p.any((x) => x.isEmpty || x == '..' || x == '.' || x.contains(':') || x.contains(r'\')))
        continue;
      final f = File('${Folder.root.path}/$key');
      if (!await f.exists()) {
        await f.parent.create(recursive: true);
        await Folder.write(f, value);
      }
    }
    return n;
  }

  /// Null when the word is not the right one.
  static Future<Map<String, Uint8List>?> _unpack(Uint8List zip, String word) => Isolate.run(() {
    try {
      final a = ZipDecoder().decodeBytes(zip, password: word.isEmpty ? null : word);
      var all = 0;
      final out = <String, Uint8List>{};
      for (final f in a.files) {
        if (!f.isFile) continue;
        // A small file that says it is huge fills no memory here.
        if ((all += f.size) > 2000000000) break;
        out[f.name] = f.content;
      }
      return out;
    } on ArchivePasswordException {
      return null;
    }
  });
}

final backupProvider = Provider<Backup>(Backup.new);

/// The things that were removed or changed in the last 30 days, the newest first.
final binProvider = StreamProvider.autoDispose<List<Row>>((ref) {
  const shown = {'places', 'lists', 'trips', 'days', 'shapes', 'alerts', 'vehicles', 'tickets', 'tracks'};
  final db = ref.watch(dbProvider);
  Future<List<Row>> read() async => [
    for (final r in (await db.all(Table.undo)).reversed)
      if (shown.contains(r['table']) && r['body'] is Map) r,
  ];
  // Each change of a table leaves a line here.
  return Stream.multi((to) {
    Future<void> tell(Object? _) => read().then((l) => to.isClosed ? null : to.add(l));
    final heard = db.changes.listen(tell);
    to.onCancel = heard.cancel;
    tell(null);
  });
});
