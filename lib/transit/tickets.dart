import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/folder.dart';
import '../core/point.dart';

/// A ticket: the text of its code, or a picture of it. It belongs to a day, to a station, or to nothing.
class Ticket {
  const Ticket({
    required this.id,
    required this.name,
    this.code = '',
    this.file = '',
    this.day = 0,
    this.station = '',
    this.at,
  });
  factory Ticket.of(Row r) => Ticket(
    id: r.id,
    name: '${r['name'] ?? ''}',
    code: '${r['code'] ?? ''}',
    file: '${r['file'] ?? ''}',
    day: (r['day'] as num?)?.toInt() ?? 0,
    station: '${r['station'] ?? ''}',
    at: r.lon == null || r.lat == null ? null : (r.lon!, r.lat!),
  );
  final String id, name, code, file, station;

  /// Midnight of its day here, Unix seconds, 0 for a ticket that is good until it is removed.
  final int day;
  final Point? at;

  File? get picture => file.isEmpty ? null : File('${Tickets.folder.path}/$file');

  /// Its day is over.
  bool get old => day > 0 && Clock.unix > day + 30 * 3600;
  bool get today => day > 0 && Clock.unix >= day - 3 * 3600 && !old;

  Map<String, Object?> toJson() => {
    'name': name,
    if (code.isNotEmpty) 'code': code,
    if (file.isNotEmpty) 'file': file,
    if (day > 0) 'day': day,
    if (station.isNotEmpty) 'station': station,
  };
}

/// The one to show at a gate: for this station and today first, then for today, then one for this station, then one that is
/// always good. Null when none fits.
Ticket? ticketFor(List<Ticket> l, {Point? at, String station = ''}) {
  int score(Ticket t) {
    if (t.old || (t.day > 0 && !t.today)) return 0;
    final here =
        (t.station.isNotEmpty && t.station.toLowerCase() == station.toLowerCase()) ||
        (t.at != null && at != null && metresBetween(t.at!, at) < 400);
    final elsewhere = !here && (t.station.isNotEmpty || t.at != null);
    return (t.today ? 4 : 1) + (here ? 3 : 0) - (elsewhere ? 1 : 0);
  }

  final best = [...l]..sort((a, b) => score(b).compareTo(score(a)));
  return best.isEmpty || score(best.first) == 0 ? null : best.first;
}

final ticketsProvider = StreamProvider.autoDispose<List<Ticket>>(
  (ref) => ref.watch(dbProvider).watch(Table.tickets).map((l) => [for (final r in l) Ticket.of(r)]),
);

abstract final class Tickets {
  static Directory get folder => Folder.folder('tickets');

  static Future<String> keep(Db db, Ticket t) =>
      db.put(Table.tickets, t.toJson(), id: t.id.isEmpty ? null : t.id, lon: t.at?.$1, lat: t.at?.$2);

  /// Copies a picture into the folder of tickets.
  static Future<String> picture(String path) async {
    final end = RegExp(r'\.(png|jpe?g|webp|heic)$', caseSensitive: false).firstMatch(path)?[0]?.toLowerCase() ?? '.jpg';
    final name = '${Db.newId()}$end';
    await File(path).copy('${folder.path}/$name');
    return name;
  }
}
