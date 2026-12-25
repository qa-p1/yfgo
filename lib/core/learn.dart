import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/api/route.dart';
import 'clock.dart';
import 'db/db.dart';
import 'lines.dart';
import 'point.dart';
import 'quiet.dart';
import 'settings.dart';
import 'spot.dart';
import 'yours.dart' show learnSetting;

export 'yours.dart' show learnSetting;

/// So many minutes the person leaves later than they said, learnt from the reminders. Counted into the next ones.
const lateSetting = Setting('learn.late', 0.0);

final learnProvider = Provider<Learn>(Learn.new);

/// What yfgo learns from the person, on the device: where they go at which hour, and how long their streets really take. The rows
/// are in the table `learnt`, so the page "What yfgo learnt" shows all of it and one button forgets it.
class Learn {
  Learn(this.ref);
  final Ref ref;
  Db get _db => ref.read(dbProvider);
  bool get on {
    final s = ref.read(settingsProvider.notifier);
    return s.get(learnSetting) && !s.get(leaveNoTrace);
  }

  /// Streets by square, kind of travel and hour, as they were read: from, to, factor, how often.
  Map<String, List<List<num>>>? _streets;

  // Streets.

  /// Three hours are one part of a day, and the weekend has its own.
  static String part(YfBy by, int when) {
    final t = moment(when);
    return '${by.name}/${t.weekday > 5 ? 'end' : 'week'}/${t.hour ~/ 3}';
  }

  static String _square(Point p) => '${(p.$1 * 10).floor()},${(p.$2 * 10).floor()}';

  Future<Map<String, List<List<num>>>> _load() async => _streets ??= {
    for (final r in await _db.all(Table.learnt))
      if (r['is'] == 'streets')
        r['part']! as String: [
          for (final l in r['list']! as List) [...(l as List).cast<num>()],
        ],
  };

  /// How long the streets of the person take at that hour.
  Future<List<YfLearnt>> streets(YfBy by, int when) async {
    final all = await _load(), of = part(by, when);
    return [
      for (final e in all.entries)
        if (e.key.startsWith('$of/'))
          for (final l in e.value)
            YfLearnt(
              from: (l[0].toDouble(), l[1].toDouble()),
              to: (l[2].toDouble(), l[3].toDouble()),
              factor: l[4].toDouble(),
            ),
    ];
  }

  /// Takes in what a drive showed. The newest counts a third, so one jam is forgotten after some good days.
  Future<void> learnStreets(YfBy by, int when, List<YfLearnt> l) async {
    if (!on || l.isEmpty) return;
    final all = await _load(), of = part(by, when);
    final touched = <String>{};
    for (final x in l) {
      final key = '$of/${_square(x.from)}';
      final list = all[key] ??= [];
      touched.add(key);
      final old = list
          .where((o) => o[0] == x.from.$1 && o[1] == x.from.$2 && o[2] == x.to.$1 && o[3] == x.to.$2)
          .firstOrNull;
      if (old == null) {
        list.add([x.from.$1, x.from.$2, x.to.$1, x.to.$2, x.factor, 1]);
      } else {
        final n = old[5] + 1, k = math.max(1 / 3, 1 / n);
        old[4] = old[4] + (x.factor - old[4]) * k;
        old[5] = n;
      }
    }
    for (final key in touched) {
      await _db.put(Table.learnt, {'is': 'streets', 'part': key, 'list': all[key]}, id: 'streets/$key', undo: false);
    }
  }

  /// Where the person walked and drove, for ways through new streets.
  Future<List<List<double>>> trodden() async => [
    for (final r in await _db.all(Table.tracks))
      if (r['line'] case final String s)
        [
          for (final p in unpackLine(s)) ...[p.$1, p.$2],
        ],
  ];

  // Trips.

  /// The person set off for a place, or arrived there.
  Future<void> went(Spot to, {Point? from, YfBy? by, int? when}) async {
    if (!on) return;
    await _db.put(
      Table.learnt,
      {
        'is': 'trip',
        'to': to.toJson(),
        if (from != null) 'from': [from.$1, from.$2],
        if (by != null) 'by': by.name,
        'when': when ?? Clock.unix,
      },
      lon: to.at.$1,
      lat: to.at.$2,
      undo: false,
    );
  }

  /// A place is never guessed again, because the person deleted it.
  Future<void> forgetPlace(Spot s) async => _db.forget(
    Table.learnt,
    ids: [
      for (final r in await _db.all(Table.learnt))
        if (r['is'] == 'trip' && Spot.fromJson((r['to']! as Map).cast()).same(s)) r.id,
    ],
  );

  /// Everything, truly gone.
  Future<void> forget() async {
    _streets = null;
    await _db.forget(Table.learnt);
    ref.read(settingsProvider.notifier).forget(lateSetting);
  }
}
