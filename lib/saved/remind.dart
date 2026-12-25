import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/running.dart';
import '../core/spot.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../world/area_online.dart';
import '../world/regions.dart';

/// "When I pass any pharmacy, remind me of plasters." One row of `Table.alerts` with `is: remind`: `words`, and `kind` or `spot`,
/// `near` (metres), `on`, `again` (it stays after it rang), `last` (when it rang).
class Reminder {
  Reminder(this.row);
  final Row row;
  String get id => row.id;
  String get words => row['words'] as String? ?? '';
  String get kind => row['kind'] as String? ?? '';
  Spot? get spot => row['spot'] is Map ? Spot.fromJson((row['spot']! as Map).cast<String, Object?>()) : null;
  double get near => (row['near'] as num?)?.toDouble() ?? 150;
  bool get on => row['on'] != false;
  bool get again => row['again'] == true;
  int get last => (row['last'] as num?)?.toInt() ?? 0;

  /// "any pharmacy", or the name of the place.
  String get where => spot != null ? titleOf(spot!) : w('Any {kind}', {'kind': Kinds.of(kind).title.toLowerCase()});
}

final _alerts = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.alerts));
final remindersProvider = Provider<List<Reminder>>(
  (ref) => [
    for (final r in ref.watch(_alerts).value ?? const <Row>[])
      if (r['is'] == 'remind') Reminder(r),
  ],
);

final remindWatch = Provider<RemindWatch>((ref) {
  final x = RemindWatch(ref);
  ref
    ..listen(remindersProvider, (_, l) => x._change(l), fireImmediately: true)
    ..listen(meProvider.select((m) => m.here), (_, h) => h == null ? null : x.at(h.at))
    ..onDispose(x._end);
  return x;
});

/// Watches the places of the reminders. Around the person it keeps the nearest matching ones, and looks for new ones after they
/// moved on, so nothing is asked of the index while they stand.
class RemindWatch {
  RemindWatch(this._ref);
  final Ref _ref;
  List<Reminder> _on = const [];
  Map<String, List<Spot>> _fences = const {};
  Point? _made;
  bool _busy = false;

  /// So many metres on, the places around are looked for again.
  static const _step = 1200.0, _around = 3000.0;

  /// The same one does not ring again for so many seconds.
  static const _rest = 6 * 3600;

  void _change(List<Reminder> all) {
    _on = all.where((r) => r.on).toList();
    _made = null;
    // In a moment: a provider may not change another one while it is made.
    Future.microtask(() {
      final me = _ref.read(meProvider.notifier);
      if (_on.isEmpty) {
        me.done(this);
        Running.off(this).ignore();
      } else {
        me.need(this, Need.quiet);
        Running.on(
          this,
          title: w('Reminders by place'),
          text: wn(_on.length, '{n} waits for its place', '{n} wait for their places'),
        ).ignore();
        final at = _ref.read(meProvider).at;
        if (at != null) this.at(at);
      }
    });
  }

  void _end() => Running.off(this).ignore();

  Future<void> at(Point me) async {
    if (_on.isEmpty || _busy) return;
    _busy = true;
    try {
      if (_made == null || metresBetween(_made!, me) > _step) await _fence(me);
      for (final r in [..._on]) {
        if (Clock.unix - r.last < _rest) continue;
        final hit = (_fences[r.id] ?? const <Spot>[]).where((s) => metresBetween(s.at, me) <= r.near).firstOrNull;
        if (hit != null) await _ring(r, hit, me);
      }
    } on Object catch (e) {
      Log.warn('remind', e);
    } finally {
      _busy = false;
    }
  }

  Future<void> _fence(Point me) async {
    final kinds = {
      for (final r in _on)
        if (r.spot == null) r.kind,
    };
    final index = kinds.isEmpty ? null : await _ref.read(areaOnlineProvider).best(me);
    final near = <String, List<Spot>>{};
    for (final k in kinds) {
      final l = await index?.near(
        lon: me.$1,
        lat: me.$2,
        only: YfFilter(flags: const [], open: false, kinds: [k]),
        within: _around,
        most: 40,
        when: Clock.unix,
      );
      near[k] = [for (final n in l ?? const <YfNear>[]) Spot.of(n.place)];
    }
    _fences = {
      for (final r in _on) r.id: [?r.spot, if (r.spot == null) ...?near[r.kind]],
    };
    _made = me;
  }

  Future<void> _ring(Reminder r, Spot s, Point me) async {
    final name = titleOf(s), far = metresBetween(me, s.at).round();
    await Tell.now(
      TellId.of(r.id),
      r.words,
      far < 30
          ? w('{place} is right here.', {'place': name})
          : w('{place}, {n} m from you.', {'place': name, 'n': far}),
      route: '/remind',
    );
    // One that rang once is done. It stays in the list, switched off, so it can be used again.
    await _ref
        .read(dbProvider)
        .put(Table.alerts, {...r.row.body, 'last': Clock.unix, if (!r.again) 'on': false}, id: r.id, undo: false);
  }
}
