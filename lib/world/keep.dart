import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Row, Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/about.dart';
import '../core/bridge/api/area.dart';
import '../core/clock.dart';
import '../core/db/db.dart';
import '../core/folder.dart';
import '../core/log.dart';
import '../core/net/line.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/tell.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';
import 'download.dart';
import 'regions.dart';

/// What yfgo keeps by itself: `''` not asked yet, `yes`, `no`.
const keepHome = Setting('offline.keep.home', '');
const keepTrips = Setting('offline.keep.trips', '');

/// So much stays free on the device, in GB.
const keepFree = Setting('offline.keep.free', 3);
const _asked = Setting<List<String>>('offline.keep.asked', []);

/// A trip that has not ended. Rows of `trips` are read with `name`, `start` and `end` (Unix seconds) and `stops`, a list of
/// `[lon, lat]`; `lib/trips` writes them so.
class Coming {
  const Coming(this.id, this.name, this.start, this.end, this.stops);
  final String id, name;
  final int start, end;
  final List<Point> stops;

  static Coming? of(Row r) {
    final l = r['stops'], start = r['start'], end = r['end'];
    if (l is! List || start is! num) return null;
    final stops = <Point>[
      for (final s in l)
        if (s is List && s.length >= 2 && s[0] is num && s[1] is num)
          ((s[0] as num).toDouble(), (s[1] as num).toDouble()),
    ];
    if (stops.isEmpty) return null;
    return Coming(r.id, '${r['name'] ?? ''}', start.toInt(), end is num ? end.toInt() : start.toInt(), stops);
  }
}

/// Trips that begin within three weeks or go on now, the next one first.
List<Coming> coming(List<Row> rows, int now) => [
  for (final r in rows)
    if (Coming.of(r) case final c? when c.end + 86400 > now && c.start < now + 21 * 86400) c,
]..sort((a, b) => a.start.compareTo(b.start));

/// What is still missing of the places that matter: home with 15 km, and 10 km around each stop of a trip that comes.
List<Wish> missing({
  required Point? home,
  required List<Coming> trips,
  required bool Function(Point) covered,
  required List<String> languages,
}) {
  String around(List<Point> l, double metres) => l.length == 1
      ? YfShape.circle(lon: l.first.$1, lat: l.first.$2, metres: metres).toJson()
      : YfShape.all(
          shapes: [for (final p in l) YfShape.circle(lon: p.$1, lat: p.$2, metres: metres).toJson()],
        ).toJson();
  Wish wish(String id, String name, String shape) => Wish(
    id: id,
    name: name,
    shape: shape,
    parts: const {Part.map, Part.places, Part.routes, Part.times},
    root: Folder.folder('regions'),
    languages: languages,
  );
  return [
    if (home != null && !covered(home)) wish('home', w('Around home'), around([home], 15000)),
    for (final t in trips)
      if ([
            for (final s in t.stops)
              if (!covered(s)) s,
          ]
          case final l when l.isNotEmpty)
        wish('trip-${t.id}', t.name.isEmpty ? w('My trip') : t.name, around(l, 10000)),
  ];
}

final keepProvider = Provider<Keep>((ref) {
  final k = Keep(ref);
  ref.onDispose(k.close);
  return k;
});

class Keep {
  Keep(this._ref) {
    _ref.listen(rowsProvider(Table.trips), (_, _) => look());
    _ref.listen(roleProvider('home'), (_, _) => look());
    _ref.listen(mayLoadProvider, (_, _) => look());
    _clock = Timer.periodic(const Duration(hours: 3), (_) => look());
  }
  final Ref _ref;
  Timer? _clock;
  bool _busy = false;

  List<Wish> wanted() {
    final s = _ref.read(settingsProvider.notifier), regions = _ref.read(regionsProvider);
    bool covered(Point p) => regions.any((r) {
      if (!r.parts.containsKey(Part.map)) return false;
      try {
        return YfShape.fromJson(text: r.shape).has(lon: p.$1, lat: p.$2);
      } on Object {
        return false;
      }
    });
    return missing(
      home: s.get(keepHome) == 'no' ? null : _ref.read(roleProvider('home'))?.spot.at,
      trips: s.get(keepTrips) == 'no'
          ? const []
          : coming(_ref.read(rowsProvider(Table.trips)).value ?? const [], Clock.unix),
      covered: covered,
      languages: {Words.language, 'en'}.toList(),
    );
  }

  /// Asks once for each kind. After a yes it loads what is missing whenever that costs nothing and there is room.
  Future<void> look() async {
    if (_busy) return;
    _busy = true;
    try {
      final s = _ref.read(settingsProvider.notifier);
      for (final x in wanted()) {
        final trip = x.id.startsWith('trip-');
        final said = s.get(trip ? keepTrips : keepHome);
        if (said == 'yes') {
          if (!_ref.read(mayLoadProvider)) continue;
          final room = yfFreeSpace(folder: Folder.root.path);
          if (room != null && room.free < s.get(keepFree) * 1000000000) continue;
          if (_ref.read(downloadsProvider).any((l) => l.wish.id == x.id)) continue;
          await _ref.read(downloadsProvider.notifier).start(x);
        } else if (trip && !s.get(_asked).contains(x.id)) {
          s.put(_asked, [...s.get(_asked), x.id]);
          await Tell.now(
            x.id.hashCode & 0xffff,
            w('Keep the map of {name}?', {'name': x.name}),
            w('Then it works there without internet. yfgo asks this only once.'),
            route: '/offline/before',
          );
        }
      }
    } on Object catch (e) {
      Log.warn('keep', e);
    } finally {
      _busy = false;
    }
  }

  void close() => _clock?.cancel();
}

/// The rules by which yfgo saves maps by itself before a trip.
class BeforePage extends ConsumerWidget {
  const BeforePage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.read(settingsProvider.notifier), a = ref.watch(amountsProvider);
    final home = ref.watch(roleProvider('home'));
    ref
      ..watch(regionsProvider)
      ..watch(downloadsProvider)
      ..watch(rowsProvider(Table.trips))
      ..watch(setting(keepHome))
      ..watch(setting(keepTrips));
    final l = ref.read(keepProvider).wanted(), trips = ref.watch(setting(keepTrips)) == 'yes';
    void put(Setting<String> x, bool on) {
      s.put(x, on ? 'yes' : 'no');
      if (on) ref.read(keepProvider).look().ignore();
    }

    return MapPage(
      head: PageTop(w('Before a trip')),
      children: [
        RowsCard([
          YfSwitchRow(
            icon: Ph.house,
            title: w('Where you live'),
            detail: home == null
                ? w('Say first which place is your home, on its page.')
                : w('15 km around {name}', {'name': home.spot.name}),
            value: ref.watch(setting(keepHome)) == 'yes',
            onChanged: home == null ? null : (v) => put(keepHome, v),
          ),
          YfSwitchRow(
            icon: Ph.suitcase,
            title: w('Where you are going'),
            detail: w('Three weeks before a trip, 10 km around each stop'),
            value: trips,
            onChanged: (v) => put(keepTrips, v),
          ),
          YfSliderRow(
            label: w('Leave free'),
            value: ref.watch(setting(keepFree)).toDouble(),
            min: 1,
            max: 20,
            unit: ' GB',
            onChanged: (v) => s.put(keepFree, v.round()),
          ),
        ]),
        if (l.isNotEmpty)
          RowsCard([
            for (final x in l)
              YfRow(
                icon: x.id == 'home' ? Ph.house : Ph.suitcase,
                title: x.name,
                detail: ref.read(downloadsProvider).any((d) => d.wish.id == x.id)
                    ? w('On its way')
                    : w('Not saved yet'),
                trailing: YfIconButton(
                  icon: Ph.downloadSimple,
                  label: w('Save'),
                  onTap: () => ref.read(downloadsProvider.notifier).start(x),
                ),
              ),
          ])
        else
          CalmCard(
            w('Everything you need soon is here.'),
            icon: Ph.checkCircle,
            detail: ref.watch(regionsProvider).isEmpty
                ? w('No trip is planned in the next three weeks.')
                : w('{n} of maps on this device', {
                    'n': a.bytes(ref.watch(regionsProvider).fold<int>(0, (x, r) => x + r.size)),
                  }),
            action: w('Offline maps'),
            onAction: () => context.push('/offline'),
          ),
      ],
    );
  }
}
