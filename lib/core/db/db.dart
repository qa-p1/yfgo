import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide Table;
import 'package:drift/drift.dart' as drift show Table;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clock.dart';
import '../folder.dart';

/// What the person has. Every row has an `id`, when it was `changed` and whether it is `gone`, so devices can join their
/// data and everything can be undone. What is in a row is JSON, so a newer app adds fields without moving anything.
enum Table {
  places,
  lists,
  trips,
  days,
  tracks,
  visits,
  searches,
  vehicles,
  fills,
  alerts,
  learnt,
  asked,
  undo,
  shapes,
  tickets,
}

class Row {
  const Row(this.id, this.body, {this.changed = 0, this.gone = false, this.lon, this.lat});
  final String id;
  final Map<String, Object?> body;

  /// Milliseconds since 1970, moved on so that a later change always has a larger number.
  final int changed;
  final bool gone;

  /// For questions about what is near.
  final double? lon, lat;

  Object? operator [](String key) => body[key];
}

final dbProvider = Provider<Db>((ref) {
  final db = Db(NativeDatabase.createInBackground(Folder.file('yfgo.db')));
  ref.onDispose(db.close);
  return db;
});

/// All rows of a table that are not gone, again after each change.
final rowsProvider = StreamProvider.autoDispose.family<List<Row>, Table>((ref, t) => ref.watch(dbProvider).watch(t));

class Db extends GeneratedDatabase {
  Db(super.e);

  factory Db.memory() => Db(NativeDatabase.memory());
  factory Db.file(File f) => Db(NativeDatabase(f));

  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo<drift.Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async => _make(),
    beforeOpen: (_) async {
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA secure_delete = ON'); // what is forgotten is gone from the disk
      await _make();
    },
  );

  Future<void> _make() async {
    for (final t in Table.values) {
      await customStatement(
        'CREATE TABLE IF NOT EXISTS ${t.name} (id TEXT PRIMARY KEY, changed INTEGER NOT NULL, gone INTEGER NOT NULL, '
        'lon REAL, lat REAL, body TEXT NOT NULL) WITHOUT ROWID',
      );
      await customStatement('CREATE INDEX IF NOT EXISTS ${t.name}_changed ON ${t.name} (changed)');
    }
  }

  static int _last = 0;
  static int _stamp() => _last = max(_last + 1, Clock.now().millisecondsSinceEpoch);

  final _changes = StreamController<Table>.broadcast();

  /// Which table changed.
  Stream<Table> get changes => _changes.stream;

  static Row _row(QueryRow r) => Row(
    r.read<String>('id'),
    (jsonDecode(r.read<String>('body')) as Map).cast<String, Object?>(),
    changed: r.read<int>('changed'),
    gone: r.read<int>('gone') != 0,
    lon: r.readNullable<double>('lon'),
    lat: r.readNullable<double>('lat'),
  );

  Future<List<Row>> all(Table t, {bool gone = false}) async => [
    for (final r in await customSelect(
      'SELECT * FROM ${t.name} WHERE gone = ? ORDER BY id',
      variables: [Variable(gone ? 1 : 0)],
    ).get())
      _row(r),
  ];

  /// All rows now and after each change. A change that comes while the rows are read is not missed.
  Stream<List<Row>> watch(Table t) => Stream.multi((to) {
    var run = 0;
    Future<void> read() async {
      final mine = ++run;
      try {
        final l = await all(t);
        if (mine == run && !to.isClosed) to.add(l);
      } on Object catch (e, at) {
        if (mine == run && !to.isClosed) to.addError(e, at);
      }
    }

    final heard = changes.where((c) => c == t).listen((_) => read());
    to.onCancel = heard.cancel;
    read();
  });

  Future<Row?> one(Table t, String id) async {
    final l = await customSelect('SELECT * FROM ${t.name} WHERE id = ?', variables: [Variable(id)]).get();
    return l.isEmpty ? null : _row(l.first);
  }

  /// Rows that changed after a moment, also the gone ones. For the other devices.
  Future<List<Row>> since(Table t, int changed) async => [
    for (final r in await customSelect(
      'SELECT * FROM ${t.name} WHERE changed > ? ORDER BY changed',
      variables: [Variable(changed)],
    ).get())
      _row(r),
  ];

  /// Writes a row and gives back its id. What was there before can be brought back for 30 days, unless [undo] is off.
  Future<String> put(
    Table t,
    Map<String, Object?> body, {
    String? id,
    double? lon,
    double? lat,
    bool undo = true,
  }) async {
    final to = id ?? newId();
    await _write(
      t,
      Row(to, body, changed: _stamp(), lon: lon, lat: lat),
      undo: undo,
    );
    return to;
  }

  Future<void> remove(Table t, String id, {bool undo = true}) async {
    final r = await one(t, id);
    if (r == null || r.gone) return;
    await _write(
      t,
      Row(id, r.body, changed: _stamp(), gone: true, lon: r.lon, lat: r.lat),
      undo: undo,
    );
  }

  /// Takes a row from another device. The newer one stays, and of two at the same moment the larger text, so all devices end
  /// with the same.
  Future<bool> join(Table t, Row other) async {
    final mine = await one(t, other.id);
    if (mine != null) {
      final a = other.changed.compareTo(mine.changed);
      if (a < 0 || (a == 0 && jsonEncode(other.body).compareTo(jsonEncode(mine.body)) <= 0 && other.gone == mine.gone))
        return false;
    }
    await _write(t, other, undo: false);
    _last = max(_last, other.changed);
    return true;
  }

  Future<void> _write(Table t, Row r, {required bool undo}) async {
    await transaction(() async {
      if (undo && t != Table.undo) {
        final old = await one(t, r.id);
        await customInsert(
          'INSERT INTO undo (id, changed, gone, body) VALUES (?, ?, 0, ?)',
          variables: [
            Variable(newId()),
            Variable(_stamp()),
            Variable(
              jsonEncode({
                'table': t.name,
                'id': r.id,
                'body': old?.body,
                'gone': old?.gone ?? true,
                'lon': old?.lon,
                'lat': old?.lat,
              }),
            ),
          ],
        );
        await customUpdate('DELETE FROM undo WHERE changed < ?', variables: [Variable(_last - 30 * 86400 * 1000)]);
      }
      await customInsert(
        'INSERT OR REPLACE INTO ${t.name} (id, changed, gone, lon, lat, body) VALUES (?, ?, ?, ?, ?, ?)',
        variables: [
          Variable(r.id),
          Variable(r.changed),
          Variable(r.gone ? 1 : 0),
          Variable(r.lon),
          Variable(r.lat),
          Variable(jsonEncode(r.body)),
        ],
      );
    });
    _held == null ? _changes.add(t) : _held!.add(t);
  }

  Set<Table>? _held;

  /// Many changes as one: all or none, and whoever listens hears of them once at the end.
  Future<void> together(Future<void> Function() work) async {
    if (_held != null) return work();
    final held = _held = {};
    try {
      await transaction(work);
    } finally {
      _held = null;
    }
    held.forEach(_changes.add);
  }

  /// Brings the last change back, or the one with this id in the `undo` table. Null when there is nothing to undo.
  Future<Table?> undo([String? id]) async {
    final l = await customSelect(
      id == null ? 'SELECT * FROM undo ORDER BY changed DESC LIMIT 1' : 'SELECT * FROM undo WHERE id = ?',
      variables: [if (id != null) Variable(id)],
    ).get();
    if (l.isEmpty) return null;
    final u = _row(l.first), t = Table.values.byName(u['table']! as String);
    final now = await one(t, u['id']! as String);
    final body = (u['body'] as Map?)?.cast<String, Object?>() ?? now?.body ?? const {};
    await _write(
      t,
      Row(
        u['id']! as String,
        body,
        changed: _stamp(),
        gone: u['gone'] == true,
        lon: (u['lon'] as num?)?.toDouble(),
        lat: (u['lat'] as num?)?.toDouble(),
      ),
      undo: false,
    );
    await customUpdate('DELETE FROM undo WHERE id = ?', variables: [Variable(u.id)]);
    _changes.add(Table.undo);
    return t;
  }

  /// Truly gone: from the table, the undo list and the file itself. For the diary and "forget".
  Future<void> forget(Table t, {String? id, Iterable<String>? ids}) async {
    final some = [?id, ...?ids];
    if (id == null && ids == null) {
      await customUpdate('DELETE FROM ${t.name}');
      await customUpdate("DELETE FROM undo WHERE json_extract(body, '\$.table') = ?", variables: [Variable(t.name)]);
    } else {
      if (some.isEmpty) return;
      final list = [Variable(jsonEncode(some))];
      const any = '(SELECT value FROM json_each(?))';
      await customUpdate('DELETE FROM ${t.name} WHERE id IN $any', variables: list);
      await customUpdate("DELETE FROM undo WHERE json_extract(body, '\$.id') IN $any", variables: list);
    }
    await customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    await customStatement('VACUUM');
    _changes.add(t);
  }

  static final _random = Random.secure();

  /// UUID 7: the time first, so ids sort by when they were made.
  static String newId() {
    final t = Clock.now().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
    String r(int bits, int n) => _random.nextInt(1 << bits).toRadixString(16).padLeft(n, '0');
    return '${t.substring(0, 8)}-${t.substring(8)}-7${r(12, 3)}-${(8 + _random.nextInt(4)).toRadixString(16)}${r(12, 3)}-${r(24, 6)}${r(24, 6)}';
  }

  @override
  Future<void> close() async {
    await _changes.close();
    await super.close();
  }
}
