import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/clock.dart';
import '../core/log.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import 'download.dart';
import 'far.dart';
import 'regions.dart';

/// New maps come by themselves at night on Wi-Fi.
const updatesAlone = Setting('offline.updates', true);

/// Whether there is newer data for a region.
bool isNewer(WorldList world, Region r) =>
    r.parts.containsKey(Part.map) &&
    r.versions[Part.map] != world.map.id &&
    world.made.millisecondsSinceEpoch ~/ 1000 > r.made;

/// Whether an update may begin now without being asked for: on Wi-Fi between one and five at night, or at any hour of the day
/// when the region is so old that no night has worked.
bool mayUpdate({required Line line, required DateTime now, required int made}) =>
    line == Line.free && (now.hour >= 1 && now.hour < 5 || now.millisecondsSinceEpoch ~/ 1000 - made > 75 * 86400);

/// The wish that makes a region new. What it holds stays the same.
Wish updateOf(Region r) => Wish(
  id: r.id,
  name: r.name,
  shape: r.shape,
  parts: r.parts.keys.toSet(),
  root: r.folder.parent,
  auto: r.auto,
  update: true,
  languages: {Words.language, 'en'}.toList(),
);

/// Looks every half hour while yfgo is open, and when the background work of the system wakes it.
final updatesProvider = Provider<Updates>((ref) {
  final u = Updates(ref);
  ref.onDispose(u.close);
  return u;
});

class Updates {
  Updates(this._ref) {
    _ref.listen(lineProvider, (_, l) => l == Line.free ? look() : null);
    _clock = Timer.periodic(const Duration(minutes: 30), (_) => look());
  }
  final Ref _ref;
  Timer? _clock;

  /// [woken]: the system has chosen this moment, at night on Wi-Fi or while the phone charges.
  Future<int> look({bool woken = false}) async {
    final s = _ref.read(settingsProvider.notifier);
    if (!s.get(updatesAlone) || s.get(onlyOffline)) return 0;
    final now = DateTime.fromMillisecondsSinceEpoch(Clock.unix * 1000);
    final regions = [
      for (final r in _ref.read(regionsProvider))
        if (woken || mayUpdate(line: _ref.read(lineProvider), now: now, made: r.made)) r,
    ];
    if (regions.isEmpty) return 0;
    try {
      final world = await _ref.sure(worldListProvider.future);
      var n = 0;
      for (final r in regions) {
        if (!isNewer(world, r) || _ref.read(downloadsProvider).any((l) => l.wish.id == r.id)) continue;
        await _ref.read(downloadsProvider.notifier).start(updateOf(r));
        n++;
      }
      return n;
    } on Object catch (e) {
      Log.say('updates', '$e');
      return 0;
    }
  }

  void close() => _clock?.cancel();
}
