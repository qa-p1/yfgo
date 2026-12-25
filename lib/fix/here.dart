import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/fixes.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../world/regions.dart';

const askHere = Setting('fix.ask', true);
const _asked = Setting('fix.asked', 0);

/// A place that the data is not sure about and that the person stands in front of. At most one a day.
final doubtProvider = FutureProvider.autoDispose<Spot?>((ref) async {
  if (!ref.watch(setting(askHere)) || Clock.unix - ref.watch(setting(_asked)) < 86400) return null;
  // Only somebody who stands, and whose place is sure to a few metres.
  final at = ref.watch(
    meProvider.select((m) {
      final h = m.here;
      if (h == null || h.old || h.off > 15 || h.speed > 0.7) return null;
      return ((h.at.$1 * 5000).round() / 5000, (h.at.$2 * 5000).round() / 5000);
    }),
  );
  final here = ref.read(meProvider).at;
  if (at == null || here == null) return null;
  final said = ref.read(fixesProvider), index = (await ref.watch(engineProvider.future)).index;
  if (index == null) return null;
  try {
    final l = await index.near(
      lon: here.$1,
      lat: here.$2,
      only: const YfFilter(flags: [], open: false, kinds: []),
      within: 25,
      most: 20,
      when: 0,
    );
    return l
        .where((n) => n.place.source == 'overture' && n.place.name.isNotEmpty && n.place.known < 0.35)
        .map((n) => Spot.of(n.place))
        .where((s) => saidOf(said, s) == null)
        .firstOrNull;
  } on Object catch (e) {
    Log.warn('here', e);
    return null;
  }
});

/// "Is Sharma Tea Stall still here?" on the start page.
class StillHere extends ConsumerWidget {
  const StillHere({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(doubtProvider).value;
    if (s == null) return const SizedBox.shrink();
    void say(String? what) {
      ref.read(settingsProvider.notifier).put(_asked, Clock.unix);
      if (what != null) ref.read(fixes).keep(what, s);
    }

    return YfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(
            w('Is {place} still here?', {'place': titleOf(s)}),
            style: YfType.strong.copyWith(color: context.yf.ink),
          ),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: YfQuietButton(label: w('Yes'), onTap: () => say('here')),
              ),
              Expanded(
                child: YfQuietButton(label: w('No'), onTap: () => say('gone')),
              ),
              Expanded(
                child: YfQuietButton(label: w('Not now'), onTap: () => say(null)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
