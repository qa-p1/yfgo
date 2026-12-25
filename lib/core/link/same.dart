import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/api/link.dart';
import '../clock.dart';
import '../db/db.dart';
import '../log.dart';
import '../net/client.dart';
import '../net/relays.dart';
import '../settings.dart';
import '../spot.dart';
import '../yours.dart';
import 'live.dart';

/// What some devices have in common.
enum SameWhat {
  /// All that you own, on all your devices.
  all,

  /// One list, with friends.
  list,

  /// One trip, with friends.
  trip,
}

/// Something that is kept the same on several devices. Whoever knows the secret takes part.
@immutable
class Same {
  const Same({required this.secret, required this.what, this.id = '', this.name = ''});
  factory Same.fromJson(Map<String, Object?> j) => Same(
    secret: '${j['s']}',
    what: SameWhat.values.asNameMap()[j['w']] ?? SameWhat.all,
    id: '${j['i'] ?? ''}',
    name: '${j['n'] ?? ''}',
  );
  Map<String, Object?> toJson() => {
    's': secret,
    'w': what.name,
    if (id.isNotEmpty) 'i': id,
    if (name.isNotEmpty) 'n': name,
  };

  final String secret, id, name;
  final SameWhat what;

  /// Into how many sealed parts it goes. A change sends only its part again.
  int get parts => what == SameWhat.all ? 24 : 2;

  /// What the other device scans or opens.
  String get link => 'yfgo://same/${what.name}/$id#$secret';

  static Same? read(String text) {
    final m = RegExp(r'yfgo://same/(all|list|trip)/([\w-]{0,64})#([A-Za-z0-9_-]{43})(?![A-Za-z0-9_-])')
        .firstMatch(text);
    return m == null ? null : Same(secret: m[3]!, what: SameWhat.values.byName(m[1]!), id: m[2]!);
  }

  /// The secret of one part.
  String part(int i) {
    final b = base64Url.decode(base64Url.normalize(secret));
    return yfSecret(dice: Uint8List.fromList([b.first ^ (i + 1), ...b.skip(1)]));
  }
}

@immutable
class SameState {
  const SameState({this.all = const [], this.others = const {}, this.there = false, this.large = false, this.when = 0});
  final List<Same> all;

  /// Devices that were heard, by the secret.
  final Map<String, Set<String>> others;
  final bool there;

  /// A part is too large for the relays.
  final bool large;

  /// The last change that came in, Unix seconds.
  final int when;
  Same? of(SameWhat what, [String id = '']) => all.where((s) => s.what == what && s.id == id).firstOrNull;
  SameState copy({List<Same>? all, Map<String, Set<String>>? others, bool? there, bool? large, int? when}) => SameState(
    all: all ?? this.all,
    others: others ?? this.others,
    there: there ?? this.there,
    large: large ?? this.large,
    when: when ?? this.when,
  );
}

const _kept = Setting<List<Object?>>('same.all', []);
const _writer = Setting('same.writer', '');

/// When the things of a shared list were changed, as the others said it: `list id/place` to milliseconds.
const _seen = Setting<Map<String, Object?>>('same.seen', {});

final sameProvider = NotifierProvider<SameNow, SameState>(SameNow.new);

/// Keeps rows the same on several devices. Each device says all that it has, sealed, and takes from the others what is newer.
/// Relays only pass it on and cannot read it. Nobody has to be there at the same time.
class SameNow extends Notifier<SameState> {
  static const tables = [
    Table.places,
    Table.lists,
    Table.trips,
    Table.days,
    Table.vehicles,
    Table.fills,
    Table.alerts,
    Table.visits,
    Table.tickets, //
    Table.shapes,
  ];

  /// More than this in one part is refused by some relays.
  static const most = 24000;

  /// Rows that are gone are told for so long, so that a device that slept brings nothing back.
  static const goneFor = 90 * 86400 * 1000;

  /// How long after a change the others are told, for tests.
  @visibleForTesting
  static Duration wait = const Duration(seconds: 3);

  Relays? _relays;
  final Map<String, List<YfRoom>> _rooms = {};
  final Map<String, String> _said = {};
  Timer? _soon;
  StreamSubscription<Table>? _changes;
  bool _busy = false;

  @override
  SameState build() {
    ref.onDispose(() {
      _soon?.cancel();
      _changes?.cancel();
      _relays?.close();
    });
    ref.listen(settingsProvider.select((s) => Settings.read(s, onlyOffline)), (_, off) {
      if (state.all.isEmpty) return;
      _relays?.close();
      _relays = null;
      if (!off) _enter();
    });
    final l = [
      for (final j in ref.read(settingsProvider.notifier).get(_kept))
        if (j is Map) Same.fromJson(j.cast<String, Object?>()),
    ];
    if (l.isNotEmpty) Future.microtask(_enter);
    return SameState(all: l);
  }

  Same start(SameWhat what, {String id = '', String name = ''}) {
    final old = state.of(what, id);
    if (old != null) return old;
    final s = Same(secret: LiveNow.newSecret(32), what: what, id: id, name: name);
    _add(s);
    return s;
  }

  /// Takes part in what a link says. Null when it is none.
  Same? join(String text) {
    final s = Same.read(text);
    if (s == null) return null;
    final old = state.of(s.what, s.id);
    if (old?.secret == s.secret) return old;
    // The devices of a person are in one circle, not in two.
    if (old != null) stop(old);
    _add(s);
    return s;
  }

  void _add(Same s) {
    state = state.copy(all: [...state.all, s]);
    _keep();
    _enter();
  }

  /// What is on this device stays, and it is not told any more.
  void stop(Same s) {
    for (final (i, r) in (_rooms.remove(s.secret) ?? const <YfRoom>[]).indexed) {
      _said.remove(r.tag());
      if (i == 0) _relays?.leave(r.tag());
    }
    state = state.copy(
      all: [
        for (final x in state.all)
          if (x.secret != s.secret) x,
      ],
      others: {...state.others}..remove(s.secret),
    );
    _keep();
    if (state.all.isEmpty) {
      _relays?.close();
      _relays = null;
      _changes?.cancel();
      _changes = null;
    }
  }

  void _keep() => ref.read(settingsProvider.notifier).put(_kept, [for (final s in state.all) s.toJson()]);

  void _enter() {
    if (!ref.mounted || state.all.isEmpty) return;
    final relays = _relays ??= Relays(ref.read(clientProvider))
      ..changed = () {
        if (ref.mounted) state = state.copy(there: _relays?.there ?? false);
      };
    for (final s in state.all) {
      final rooms = _rooms[s.secret] ??= [for (var i = 0; i < s.parts; i++) YfRoom.open(secret: s.part(i))!];
      relays.listenMany(rooms.first.tag(), [for (final r in rooms) r.tag()], (e) => unawaited(_heard(s, rooms, e)));
    }
    _changes ??= ref.read(dbProvider).changes.where(tables.contains).listen((_) => _later());
    _said.clear();
    _later();
  }

  void _later() {
    _soon?.cancel();
    _soon = Timer(wait, () => unawaited(say()));
  }

  String get _own {
    final s = ref.read(settingsProvider.notifier), w = s.get(_writer);
    if (w.isNotEmpty) return w;
    final n = LiveNow.newSecret(32);
    s.put(_writer, n);
    return n;
  }

  static int _partOf(String id, int parts) {
    var h = 7;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return h % parts;
  }

  /// The rows of one thing, by the part they go in.
  Future<List<List<Object?>>> _rowsOf(Same s) async {
    final db = ref.read(dbProvider), out = [for (var i = 0; i < s.parts; i++) <Object?>[]];
    void put(Table t, Row r, [Map<String, Object?>? body]) => out[_partOf(r.id, s.parts)].add([
      t.name, r.id, r.changed, r.gone ? 1 : 0, r.gone ? const <String, Object?>{} : body ?? r.body, r.lon, r.lat, //
    ]);
    final old = Clock.now().millisecondsSinceEpoch - goneFor;
    switch (s.what) {
      case SameWhat.all:
        for (final t in tables) {
          for (final r in await db.since(t, 0)) {
            if (!r.gone || r.changed > old) put(t, r);
          }
        }
      case SameWhat.trip:
        final trip = await db.one(Table.trips, s.id);
        if (trip != null) put(Table.trips, trip);
        for (final r in await db.since(Table.days, 0)) {
          if (r['trip'] == s.id && (!r.gone || r.changed > old)) put(Table.days, r);
        }
      case SameWhat.list:
        final list = await db.one(Table.lists, s.id);
        if (list != null) put(Table.lists, list);
        // Only the place, its name and the note go to friends: not your rating, your photos or your other lists.
        final now = <String>{}, seen = {...ref.read(settingsProvider.notifier).get(_seen)};
        for (final r in await db.all(Table.places)) {
          if (r['spot'] is! Map || !((r['lists'] as List?)?.contains(s.id) ?? false)) continue;
          final y = YourPlace(r), key = _keyOf(y.spot);
          now.add(key);
          out[_partOf(key, s.parts)].add([
            'item',
            key,
            r.changed,
            0,
            {'spot': r['spot'], if (y.own.isNotEmpty) 'own': y.own, if (y.note.isNotEmpty) 'note': y.note},
            null,
            null, //
          ]);
          seen['${s.id}/$key'] = 1;
        }
        // What was in the list and is not any more was taken away here.
        for (final k in seen.keys.toList()) {
          if (!k.startsWith('${s.id}/')) continue;
          final key = k.substring(s.id.length + 1);
          if (now.contains(key)) continue;
          if (seen[k] == 1) seen[k] = Clock.now().millisecondsSinceEpoch;
          final when = (seen[k]! as num).toInt();
          if (when > old) out[_partOf(key, s.parts)].add(['item', key, when, 1, const <String, Object?>{}, null, null]);
        }
        ref.read(settingsProvider.notifier).put(_seen, seen);
    }
    return out;
  }

  static String _keyOf(Spot s) => '${s.title}@${s.at.$1.toStringAsFixed(4)},${s.at.$2.toStringAsFixed(4)}';

  static String _pack(List<Object?> rows) => base64.encode(zlib.encode(utf8.encode(jsonEncode(rows))));
  static List<Object?> _open(String text) {
    // A sealed part of a stranger cannot come here, but one of a friend may be broken.
    final b = zlib.decode(base64.decode(text));
    return b.length > 8000000 ? const [] : jsonDecode(utf8.decode(b)) as List;
  }

  /// Tells what is new here.
  Future<void> say() async {
    if (!ref.mounted) return;
    // Something changed while the rows were read: once more after it.
    if (_busy) return _later();
    _busy = true;
    try {
      var large = false;
      for (final s in state.all) {
        final rooms = _rooms[s.secret];
        if (rooms == null) continue;
        final parts = await _rowsOf(s);
        if (!ref.mounted) return;
        for (final (i, rows) in parts.indexed) {
          if (rows.isEmpty) continue;
          final text = _pack(rows), tag = rooms[i].tag();
          if (_said[tag] == text) continue;
          if (text.length > most) {
            large = true;
            continue;
          }
          _said[tag] = text;
          final now = Clock.unix;
          final e = rooms[i].write(writer: _own, dice: LiveNow.dice(44), at: now, until: now + 60 * 86400, text: text);
          if (e != null) _relays?.give(tag, e);
        }
      }
      if (state.large != large) state = state.copy(large: large);
    } on Object catch (e) {
      Log.warn('same', e);
    } finally {
      _busy = false;
    }
  }

  Future<void> _last = Future.value();
  Future<void> _heard(Same s, List<YfRoom> rooms, String event) => _last = _last.then((_) => _take(s, rooms, event));

  Future<void> _take(Same s, List<YfRoom> rooms, String event) async {
    if (!ref.mounted || state.of(s.what, s.id)?.secret != s.secret) return;
    try {
      final tags = (jsonDecode(event) as Map)['tags'] as List;
      final d = tags.whereType<List<Object?>>().where((t) => t.length > 1 && t[0] == 'd').firstOrNull?[1];
      final room = rooms.where((r) => r.tag() == d).firstOrNull, h = room?.read(event: event);
      if (h == null || h.author == _me(rooms.first)) return;
      final db = ref.read(dbProvider);
      var some = false;
      for (final x in _open(h.text)) {
        if (x is! List || x.length < 7 || x[1] is! String || x[4] is! Map) continue;
        final id = x[1]! as String,
            changed = (x[2]! as num).toInt(),
            gone = x[3] == 1,
            body = (x[4]! as Map).cast<String, Object?>();
        // A clock that runs ahead must not win for ever.
        if (changed > Clock.now().millisecondsSinceEpoch + 86400000) continue;
        if (x[0] == 'item') {
          if (s.what == SameWhat.list) some = await _item(s, id, changed, gone, body) || some;
          continue;
        }
        final t = Table.values.asNameMap()[x[0]];
        if (t == null || !tables.contains(t)) continue;
        if (s.what == SameWhat.list && (t != Table.lists || id != s.id)) continue;
        if (s.what == SameWhat.trip &&
            !(t == Table.trips && id == s.id) &&
            !(t == Table.days && (gone || body['trip'] == s.id)))
          continue;
        some =
            await db.join(
              t,
              Row(
                id,
                body,
                changed: changed,
                gone: gone,
                lon: (x[5] as num?)?.toDouble(),
                lat: (x[6] as num?)?.toDouble(),
              ),
            ) ||
            some;
      }
      if (!ref.mounted) return;
      final had = state.others[s.secret] ?? const <String>{};
      if (some || !had.contains(h.author)) {
        state = state.copy(
          others: {
            ...state.others,
            s.secret: {...had, h.author},
          },
          when: some ? Clock.unix : null,
        );
      }
    } on Object catch (e) {
      Log.warn('same', e);
    }
  }

  /// A place that a friend put into a list, or took out of it.
  Future<bool> _item(Same s, String key, int changed, bool gone, Map<String, Object?> body) async {
    final set = ref.read(settingsProvider.notifier), yours = ref.read(yourPlaces), db = ref.read(dbProvider);
    final mine = [
      for (final r in await db.all(Table.places))
        if (r['spot'] is Map) YourPlace(r),
    ].where((y) => _keyOf(y.spot) == key).firstOrNull;
    final has = mine?.lists.contains(s.id) ?? false, mark = set.get(_seen)['${s.id}/$key'];
    void note(Object v) => set.put(_seen, {...set.get(_seen), '${s.id}/$key': v});
    if (gone) {
      if (!has || mine!.row.changed > changed) return false;
      note(changed);
      await yours.set(mine.spot, {
        'lists': [
          for (final l in mine.lists)
            if (l != s.id) l,
        ],
      });
      return true;
    }
    if (has) return false;
    // It was taken out here after the friend changed it.
    if (mark is num && mark > 1 && mark >= changed) return false;
    if (body['spot'] is! Map) return false;
    final spot = Spot.fromJson((body['spot']! as Map).cast<String, Object?>());
    note(1);
    await yours.set(mine?.spot ?? spot, {
      'lists': [...?mine?.lists, s.id],
      if ((mine?.own ?? '').isEmpty && body['own'] is String) 'own': body['own'],
      if ((mine?.note ?? '').isEmpty && body['note'] is String) 'note': body['note'],
    });
    return true;
  }

  String? _name;
  String? _me(YfRoom r) => _name ??= () {
    final e = r.write(writer: _own, dice: LiveNow.dice(44), at: 1, until: 2, text: '');
    return e == null ? '' : '${(jsonDecode(e) as Map)['pubkey']}';
  }();
}
