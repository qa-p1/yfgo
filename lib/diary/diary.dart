import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/search.dart';
import '../core/bridge/api/visits.dart';
import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/folder.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/quiet.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../world/address.dart';
import '../world/area_online.dart';

/// Off until the person switches it on.
const diaryOn = Setting('diary.on', false);

/// Where the device was at a moment.
class Seen {
  const Seen(this.at, this.when, {this.off = 0, this.speed = -1, this.height});
  final Point at;
  final double when, off, speed;
  final double? height;

  String write() =>
      '${at.$1.toStringAsFixed(6)},${at.$2.toStringAsFixed(6)},${when.toStringAsFixed(1)},${off.round()},'
      '${speed < 0 ? '' : speed.toStringAsFixed(1)},${height?.toStringAsFixed(0) ?? ''}';

  /// Null for a line that was cut off, or is none.
  static Seen? read(String l) {
    final p = l.split(',');
    if (p.length < 3) return null;
    final lon = double.tryParse(p[0]), lat = double.tryParse(p[1]), when = double.tryParse(p[2]);
    if (lon == null || lat == null || when == null || lon.abs() > 180 || lat.abs() > 90 || when <= 0) return null;
    double? n(int i) => i < p.length ? double.tryParse(p[i]) : null;
    return Seen((lon, lat), when, off: n(3) ?? 0, speed: n(4) ?? -1, height: n(5));
  }
}

/// `2026-12-25`, by the clock of the device.
String dayOf(num when) {
  final t = moment(when.floor());
  return '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

DateTime dateOf(String day) => DateTime.parse(day);

/// The files of the diary: one for each day, one line for each place. Nothing else has them, and what is forgotten is taken out of
/// the file itself.
class DiaryFiles {
  DiaryFiles([Directory? folder]) : _folder = folder ?? Folder.folder('diary');
  final Directory _folder;
  File _of(String day) => File('${_folder.path}/$day.csv');
  Future<void> _line = Future.value();

  /// One after the other, so that forgetting and writing never cross.
  Future<T> _turn<T>(Future<T> Function() work) {
    final done = _line.then((_) => work());
    _line = done.then<void>((_) {}, onError: (Object e) => Log.warn('diary', e));
    return done;
  }

  Future<void> add(Iterable<Seen> l) => _turn(() async {
    final by = <String, StringBuffer>{};
    for (final s in l) {
      (by[dayOf(s.when)] ??= StringBuffer()).writeln(s.write());
    }
    for (final MapEntry(:key, :value) in by.entries) {
      await _of(key).writeAsString('$value', mode: FileMode.append, flush: true);
    }
  });

  /// The days that have something, the newest first.
  Future<List<String>> days() => _turn(() async {
    final l = <String>[];
    await for (final f in _folder.list()) {
      final n = f.uri.pathSegments.last;
      if (RegExp(r'^\d{4}-\d\d-\d\d\.csv$').hasMatch(n)) l.add(n.substring(0, 10));
    }
    return l..sort((a, b) => b.compareTo(a));
  });

  Future<List<Seen>> read(String day) => _turn(() => _read(day));

  Future<List<Seen>> _read(String day) async {
    final f = _of(day);
    if (!await f.exists()) return const [];
    final l = [for (final x in const LineSplitter().convert(await f.readAsString())) ?Seen.read(x)];
    // An imported file may come after the own places of a day.
    l.sort((a, b) => a.when.compareTo(b.when));
    return l;
  }

  /// Takes everything out of a day for which [gone] says yes. An empty day has no file.
  Future<void> forget(String day, bool Function(Seen s) gone) => _turn(() async {
    final keep = [
      for (final s in await _read(day))
        if (!gone(s)) s,
    ];
    if (keep.isEmpty) {
      await Folder.remove(_of(day));
    } else {
      await Folder.write(_of(day), utf8.encode('${keep.map((s) => s.write()).join('\n')}\n'));
    }
  });

  Future<void> forgetAll() => _turn(() async {
    await for (final f in _folder.list()) {
      await f.delete(recursive: true);
    }
  });
}

final diaryFilesProvider = Provider<DiaryFiles>((ref) => DiaryFiles());

/// Goes up when something in the diary changed.
final diaryProvider = NotifierProvider<Diary, int>(Diary.new);

/// Writes down where the device is while the diary is on: at most every 60 m, and every ten minutes in one place.
class Diary extends Notifier<int> {
  Seen? _last;
  final List<Seen> _wait = [];

  @override
  int build() {
    ref
      ..listen(settingsProvider.select((s) => Settings.read(s, diaryOn)), (_, on) => _switch(on), fireImmediately: true)
      ..listen(meProvider.select((m) => m.here), (_, h) => h == null ? null : _here(h))
      ..onDispose(_flush);
    return 0;
  }

  void _switch(bool on) => Future.microtask(() {
    if (!ref.mounted) return;
    final me = ref.read(meProvider.notifier);
    on ? me.need(this, Need.quiet) : me.done(this);
  });

  void _here(Here h) {
    final set = ref.read(settingsProvider.notifier);
    if (!set.get(diaryOn) || set.get(leaveNoTrace) || h.off > 200 || h.old) return;
    final last = _last, s = Seen(h.at, h.when, off: h.off, speed: h.speed, height: h.height);
    if (last != null) {
      final far = metresBetween(last.at, s.at), time = s.when - last.when;
      if (time < 5 || far < math.max(35, h.off) && time < 600) return;
    }
    _last = s;
    _wait.add(s);
    // The disk is asked once in a while, not at each step.
    if (_wait.length >= 8 || s.when - _wait.first.when > 120) _flush();
  }

  void _flush() {
    if (_wait.isEmpty) return;
    final l = [..._wait];
    _wait.clear();
    ref.read(diaryFilesProvider).add(l).then((_) => changed()).ignore();
  }

  /// Everything that was seen is in the files now.
  Future<void> settle() async {
    if (_wait.isNotEmpty) await ref.read(diaryFilesProvider).add([..._wait]);
    _wait.clear();
  }

  void changed() {
    if (ref.mounted) state++;
  }

  Future<void> bring(List<Seen> l) async {
    await ref.read(diaryFilesProvider).add(l);
    changed();
  }

  Future<void> forgetDay(String day) => _forget([day], (_) => true);

  Future<void> forgetTime(String day, int from, int to) =>
      _forget([day], (s) => s.when >= from - 1 && s.when <= to + 1);

  /// A place is gone from every day, with everything within [metres].
  Future<void> forgetPlace(Point at, {double metres = 150}) async =>
      _forget(await ref.read(diaryFilesProvider).days(), (s) => metresBetween(s.at, at) <= metres);

  Future<void> _forget(List<String> days, bool Function(Seen s) gone) async {
    await settle();
    final files = ref.read(diaryFilesProvider), db = ref.read(dbProvider);
    for (final d in days) {
      await files.forget(d, gone);
    }
    // The names of visits go with them.
    final ids = [
      for (final r in await db.all(Table.visits))
        if (days.contains(dayOf(int.tryParse(r.id) ?? 0)) &&
            gone(Seen((r.lon ?? 0, r.lat ?? 0), (int.tryParse(r.id) ?? 0).toDouble())))
          r.id,
    ];
    if (ids.isNotEmpty) await db.forget(Table.visits, ids: ids);
    changed();
  }

  Future<void> forgetAll() async {
    _wait.clear();
    _last = null;
    final db = ref.read(dbProvider);
    await ref.read(diaryFilesProvider).forgetAll();
    await db.forget(Table.visits);
    changed();
  }

  /// The person says which place a visit was.
  Future<void> name(YfVisit v, Spot s) async {
    await ref
        .read(dbProvider)
        .put(Table.visits, {'spot': s.toJson()}, id: '${v.from}', lon: v.lon, lat: v.lat, undo: false);
    changed();
  }
}

/// The days that have something, the newest first.
final diaryDaysProvider = FutureProvider.autoDispose<List<String>>((ref) {
  ref.watch(diaryProvider);
  return ref.watch(diaryFilesProvider).days();
});

/// A day in its parts, with everything that was seen.
class DiaryDay {
  const DiaryDay(this.day, this.seen, this.parts);
  final String day;
  final List<Seen> seen;
  final List<YfDayPart> parts;

  double get metres => parts.fold(0, (a, p) => a + (p.trip?.metres ?? 0));
  double get walked => parts.fold(0, (a, p) => a + (p.trip?.by == YfMovedBy.walk ? p.trip!.metres : 0));
  Iterable<YfVisit> get visits => parts.map((p) => p.visit).nonNulls;
}

Future<DiaryDay> partsOf(String day, List<Seen> l) async => DiaryDay(
  day,
  l,
  l.isEmpty
      ? const []
      : await yfDay(
          fixes: [for (final s in l) YfSeenAt(lon: s.at.$1, lat: s.at.$2, when: s.when, off: s.off, speed: s.speed)],
        ),
);

final diaryDayProvider = FutureProvider.autoDispose.family<DiaryDay, String>((ref, day) async {
  ref.watch(diaryProvider);
  return partsOf(day, await ref.watch(diaryFilesProvider).read(day));
});

/// Which place somebody was at: said by the person, or one of their own places, or the likeliest around.
final visitSpotProvider = FutureProvider.autoDispose.family<Spot, YfVisit>((ref, v) {
  ref.watch(diaryProvider);
  return spotOfVisit(ref, v);
});

Future<Spot> spotOfVisit(Ref ref, YfVisit v) async {
  final said = await ref.read(dbProvider).one(Table.visits, '${v.from}');
  if (said?.body['spot'] case final Map<Object?, Object?> j) return Spot.fromJson(j.cast<String, Object?>());
  final at = (v.lon, v.lat);
  final own = ref.read(yourPlacesProvider).where((y) => metresBetween(y.spot.at, at) < 90).toList()
    ..sort((a, b) => metresBetween(a.spot.at, at).compareTo(metresBetween(b.spot.at, at)));
  if (own.isNotEmpty) {
    final y = own.first;
    return Spot(
      at: y.spot.at,
      name: y.own.isNotEmpty
          ? y.own
          : y.role == 'home'
          ? w('Home')
          : y.role == 'work'
          ? w('Work')
          : y.spot.title,
      kind: y.spot.kind,
      id: y.spot.id,
    );
  }
  try {
    final index = await ref.read(areaOnlineProvider).index(at);
    if (index != null) {
      final near = await index.near(
        lon: at.$1,
        lat: at.$2,
        only: const YfFilter(flags: [], open: false, kinds: []),
        within: 70,
        most: 25,
        when: v.from,
      );
      final best = likeliest([for (final n in near) (Spot.of(n.place), n.metres, n.place.known)], (v.to - v.from) / 60);
      if (best != null) return best;
      final a = await addressOn(index, at);
      final street = [a.house, a.street].where((s) => s.isNotEmpty).join(' ');
      return Spot(at: at, name: street.isNotEmpty ? street : a.area, area: a.area, source: 'you');
    }
  } on Object catch (e) {
    Log.warn('diary', e);
  }
  return Spot(at: at, source: 'you');
}

const _nobodyStays = {
  'atm',
  'bench',
  'post_box',
  'parking',
  'bus_stop',
  'gate',
  'street',
  'postcode',
  'metro_gate',
  'water',
  'recycling',
};

/// Of the places around the one that a visit of so many minutes was at. Null when none is likely.
Spot? likeliest(List<(Spot, double metres, double known)> l, double minutes) {
  Spot? best;
  var most = 0.0;
  for (final (s, metres, known) in l) {
    if (s.name.isEmpty || _nobodyStays.contains(s.kind)) continue;
    // A meal takes an hour, a bill at a counter does not.
    final fits = switch (s.kind) {
      'restaurant' || 'cafe' || 'bar' || 'cinema' || 'mall' || 'museum' || 'gym' || 'park' => minutes >= 20 ? 1.3 : 0.8,
      'office' => minutes >= 180 ? 1.2 : 0.6,
      _ => 1.0,
    };
    final k = fits * (1 + known) / (1 + metres / 18);
    if (k > most) {
      most = k;
      best = s;
    }
  }
  return most > 0.3 ? best : null;
}

/// The sums of many days.
class DiarySums {
  const DiarySums({
    this.days = 0,
    this.metres = 0,
    this.walked = 0,
    this.longest = 0,
    this.longestDay = '',
    this.highest,
    this.countries = const {},
    this.favourite,
    this.favouriteTimes = 0,
    this.early = '',
    this.streets = 0,
  });
  final int days, favouriteTimes, streets;
  final double metres, walked, longest;
  final String longestDay;
  final double? highest;
  final Set<String> countries;

  /// Where you were most often, home and work aside.
  final Point? favourite;

  /// A day on which you were up a hill at sunrise.
  final String early;
}

/// Adds up days. [zone] says in which country a point is, [skip] what does not count as a favourite: home and work.
DiarySums sumsOf(List<DiaryDay> all, String Function(Point p) zone, bool Function(Point p) skip) {
  var metres = 0.0, walked = 0.0, longest = 0.0, longestDay = '';
  double? highest;
  final countries = <String>{}, corners = <(int, int), (int, Point)>{};
  for (final d in all) {
    metres += d.metres;
    walked += d.walked;
    for (final p in d.parts) {
      final t = p.trip;
      if (t != null && t.by == YfMovedBy.walk && t.metres > longest) {
        longest = t.metres;
        longestDay = d.day;
      }
      if (p.visit case final v?) {
        final at = (v.lon, v.lat), c = zone(at);
        if (c.isNotEmpty) countries.add(c);
        if (skip(at)) continue;
        // Squares of about 150 m.
        final k = ((v.lon * 700).round(), (v.lat * 700).round());
        corners[k] = ((corners[k]?.$1 ?? 0) + 1, at);
      }
    }
    for (final s in d.seen) {
      if (s.height != null && s.off < 40 && s.height! > (highest ?? -500)) highest = s.height;
    }
  }
  final f = corners.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
  return DiarySums(
    days: all.length,
    metres: metres,
    walked: walked,
    longest: longest,
    longestDay: longestDay,
    highest: highest,
    countries: countries,
    favourite: f.isEmpty || f.first.$1 < 2 ? null : f.first.$2,
    favouriteTimes: f.isEmpty ? 0 : f.first.$1,
  );
}
