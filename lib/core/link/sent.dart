import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clock.dart';
import '../db/db.dart';
import '../settings.dart';
import '../spot.dart';
import 'live.dart' show LiveNow;
import 'same.dart';

/// A place or a trip that waits on another device of the same person. One row of `Table.shapes` with `is: sent`, so it goes the
/// same sealed way as the lists and trips do.
@immutable
class Sent {
  const Sent({required this.id, required this.to, this.stops = const [], this.by = '', this.from = '', this.when = 0});
  final String id, by, from;
  final Spot to;
  final List<Spot> stops;

  /// Unix seconds.
  final int when;
  bool get isTrip => by.isNotEmpty;
}

/// Which of the devices of a person this is. Only so that it does not show what it sent itself.
const _device = Setting('sent.device', '');

final _rows = StreamProvider<List<Row>>((ref) => ref.watch(dbProvider).watch(Table.shapes));

/// What came from the other devices in the last two days, the newest first.
final sentHere = Provider<List<Sent>>((ref) {
  final own = ref.watch(setting(_device)), old = Clock.unix - 2 * 86400;
  Spot? spot(Object? j) => j is Map ? Spot.fromJson(j.cast<String, Object?>()) : null;
  return [
    for (final r in ref.watch(_rows).value ?? const <Row>[])
      if (r['is'] == 'sent' && r['from'] != own && ((r['when'] as num?) ?? 0) > old)
        if (spot(r['to']) case final to?)
          Sent(
            id: r.id,
            to: to,
            stops: [for (final s in (r['stops'] as List?) ?? const []) ?spot(s)],
            by: '${r['by'] ?? ''}',
            from: '${r['from']}',
            when: (r['when'] as num?)?.toInt() ?? 0,
          ),
  ]..sort((a, b) => b.when.compareTo(a.when));
});

final sending = Provider<Sending>(Sending.new);

class Sending {
  Sending(this._ref);
  final Ref _ref;

  /// Whether there is another device to send to.
  bool get ready => _ref.read(sameProvider).of(SameWhat.all) != null;

  /// [by] is empty for a place, else how the person goes.
  Future<void> send(Spot to, {List<Spot> stops = const [], String by = ''}) async {
    final s = _ref.read(settingsProvider.notifier);
    if (s.get(_device).isEmpty) s.put(_device, LiveNow.newSecret(9));
    await _ref.read(dbProvider).put(Table.shapes, {
      'is': 'sent',
      'to': to.toJson(),
      if (stops.isNotEmpty) 'stops': [for (final x in stops) x.toJson()],
      if (by.isNotEmpty) 'by': by,
      'from': s.get(_device),
      'when': Clock.unix,
    }, undo: false);
  }

  /// It was opened, or is not wanted: it goes on all devices.
  Future<void> done(Sent s) => _ref.read(dbProvider).remove(Table.shapes, s.id);
}
