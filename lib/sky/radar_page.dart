import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/layers/layer.dart';
import '../map/layers/rain.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';

/// The rain of the last two hours, moving over the map.
class RadarPage extends ConsumerStatefulWidget {
  const RadarPage({super.key});
  @override
  ConsumerState<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends ConsumerState<RadarPage> with OnMap {
  late final LayersLive _layers = ref.read(layersProvider.notifier);

  /// It was on before, so it stays on when the page goes.
  late final bool _was = _layers.isOn(rainLayer);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_was) _layers.put(rainLayer, true);
      // Rain is seen from far: a whole region at once.
      hands.fly(ref.read(meProvider).at ?? hands.middle, zoom: 6.6, pitch: 0, bearing: 0);
    });
  }

  @override
  void dispose() {
    final layers = _layers, was = _was;
    if (!was) Future.microtask(() => layers.put(rainLayer, false));
    super.dispose();
  }

  @override
  void drawOnMap() {}

  @override
  Widget build(BuildContext context) {
    final p = context.yf, off = ref.watch(setting(onlyOffline)), f = ref.watch(rainProvider).value;
    final a = ref.watch(amountsProvider);
    return MapPage(
      rest: SheetRest.low,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Rain radar')),
          Text(
            off
                ? w('“Only offline” is on, so there are no pictures of the rain.')
                : f == null || f.frames.isEmpty
                ? w('Looking for the rain …')
                : w('{from} to {to}, a picture every ten minutes', {
                    'from': a.hour(f.frames.first.$1),
                    'to': a.hour(f.frames.last.$1),
                  }),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
          if (!off) const RainTime(runs: true),
        ],
      ),
      children: [
        YfQuietButton(
          label: w('What comes next here'),
          icon: Ph.cloudSun,
          onPage: true,
          onTap: () => context.push('/weather'),
        ),
        Text(
          w('Radar by RainViewer. Where no country gives its radar, the map stays empty even when it rains.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
