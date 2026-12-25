import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clock.dart';
import '../db/db.dart';
import '../log.dart';
import 'client.dart';

/// Who was asked on a day, kept for thirty days on the device, so that the list is whole after a new start too.
abstract final class AskedDays {
  static String name(int day) => '$day';
  static int get today => Clock.unix ~/ 86400;

  static Map<String, Object?> write(List<Asked> l) => {
    'list': [
      for (final a in l) {'h': a.host, 'w': a.why.name, 't': a.times, 'k': a.kept, 'b': a.bytes, 'l': a.last},
    ],
  };

  static List<Asked> read(Map<String, Object?> body) => [
    for (final x in body['list'] as List? ?? const [])
      if (x is Map && Why.values.any((w) => w.name == x['w']))
        Asked('${x['h']}', Why.values.byName('${x['w']}'))
          ..times = (x['t'] as num? ?? 0).toInt()
          ..kept = (x['k'] as num? ?? 0).toInt()
          ..bytes = (x['b'] as num? ?? 0).toInt()
          ..last = (x['l'] as num? ?? 0).toInt(),
  ];
}

/// Runs as long as the app: reads what was asked today before it was closed, and writes each change down after a moment.
final askedWatch = Provider<void>((ref) {
  final client = ref.watch(clientProvider), db = ref.watch(dbProvider);
  Timer? soon;
  var ready = false;
  Future<void> save() async {
    soon = null;
    try {
      await db.put(Table.asked, AskedDays.write(client.asked.value), id: AskedDays.name(AskedDays.today), undo: false);
    } on Object catch (e) {
      Log.warn('asked', e);
    }
  }

  void changed() {
    if (ready) soon ??= Timer(const Duration(seconds: 5), save);
  }

  client.asked.addListener(changed);
  () async {
    try {
      for (final r in await db.all(Table.asked)) {
        final day = int.tryParse(r.id) ?? 0;
        if (day < AskedDays.today - 30) await db.forget(Table.asked, id: r.id);
        if (day == AskedDays.today) client.askedBefore(AskedDays.read(r.body));
      }
    } on Object catch (e) {
      Log.warn('asked', e);
    }
    ready = true;
  }();
  ref.onDispose(() {
    client.asked.removeListener(changed);
    soon?.cancel();
  });
});
