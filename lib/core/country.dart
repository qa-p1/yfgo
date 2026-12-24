import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/api/codes.dart';
import 'clock.dart';
import 'location.dart';
import 'point.dart';
import 'settings.dart';
import 'words/money.dart';

/// Keeps the country of the person right, from the borders in the app and with no question to anyone. Money, the usual speed
/// limits and the lists of prices go by it.
void watchCountry(WidgetRef ref) {
  Point? last;
  ref.listenManual(meProvider.select((m) => m.at), (_, at) {
    if (at == null || (last != null && metresBetween(last!, at) < 2000)) return;
    last = at;
    final c = yfZone(lon: at.$1, lat: at.$2, when: Clock.unix).country;
    final s = ref.read(settingsProvider.notifier);
    if (c.isNotEmpty && s.get(countrySetting) != c) s.put(countrySetting, c);
  }, fireImmediately: true);
}
