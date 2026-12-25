import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/db.dart' hide Row;
import '../core/point.dart';
import '../core/yours.dart';
import '../world/film.dart';
import 'legs.dart';
import 'trip.dart';

/// A trip as chapters, one for each day that has places: for its film and its book. Ways that are not known yet are straight.
Future<List<Chapter>> chaptersOf(WidgetRef ref, Trip t, String Function(int day) name) async {
  final out = <Chapter>[];
  final yours = [
    for (final r in await ref.read(dbProvider).all(Table.places))
      if (r['spot'] is Map) YourPlace(r),
  ];
  for (var d = 0; d < t.days && ref.context.mounted; d++) {
    // The times of a day come one after the other. Ten seconds are enough for the ways, else they are straight.
    final hold = ref.listenManual(dayProvider((t.id, d)), (_, _) {});
    try {
      for (var i = 0; i < 100 && ref.context.mounted && (hold.read()?.busy ?? true); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!ref.context.mounted) return out;
      final v = hold.read();
      if (v == null || v.stands.isEmpty) continue;
      final line = <Point>[], stops = <FilmStop>[];
      for (final s in v.stands) {
        final leg = s.leg?.line ?? const <Point>[];
        line.addAll(leg.isNotEmpty ? leg : [s.stop.spot.at]);
        final y = yours.where((y) => y.spot.same(s.stop.spot)).firstOrNull;
        stops.add(
          FilmStop(
            s.stop.spot,
            at: line.length - 1,
            come: s.come,
            note: s.stop.note.isNotEmpty ? s.stop.note : y?.note ?? '',
            photos: y?.photos ?? const [],
          ),
        );
      }
      out.add(
        Chapter(t.title(d).isEmpty ? name(d) : t.title(d), line, stops, under: t.title(d).isEmpty ? '' : name(d)),
      );
    } finally {
      hold.close();
    }
  }
  return out;
}
