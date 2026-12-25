import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/codes.dart';
import '../core/bridge/api/view.dart';
import '../core/clock.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../place/place.dart';
import '../world/sizes.dart';
import 'from_here.dart';

final _names = FutureProvider.autoDispose(
  (ref) async => (await ref.watch(landsProvider.future)).list(language: Words.language),
);

/// Digs a tunnel through the middle of the world.
class OtherSidePage extends ConsumerStatefulWidget {
  const OtherSidePage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<OtherSidePage> createState() => _OtherSidePageState();
}

class _OtherSidePageState extends ConsumerState<OtherSidePage> with OnMap {
  late Spot _from = startOf(ref, widget.spot);
  bool _there = true, _flown = false;

  Point get _other => yfAntipode(lon: _from.at.$1, lat: _from.at.$2);

  @override
  void drawOnMap() {
    final at = _there ? _other : _from.at;
    hands.mark([Pin(at, icon: _there ? 'flag' : 'place')]);
    if (!_flown) {
      _flown = true;
      hands.fly(at, zoom: 3.4, pitch: 0);
    }
  }

  void _put(VoidCallback change) {
    setState(change);
    _flown = false;
    redraw();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), o = _other;
    final z = yfZone(lon: o.$1, lat: o.$2, when: Clock.unix);
    final land = z.country.isEmpty
        ? null
        : ref.watch(_names).value?.where((l) => l.code == z.country).firstOrNull?.name;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Dig a tunnel')),
          Text(
            land == null ? w('You would come out in the sea.') : w('You would come out in {land}.', {'land': land}),
            style: YfType.heading.copyWith(color: p.ink),
          ),
          Text(
            w('It is {t} there now. The tunnel is {way} long, and a fall through it takes 42 minutes.', {
              't': a.hour(Clock.unix, zone: z.offset),
              'way': a.way(12742000),
            }),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        YfSegmented<bool>(
          values: const [true, false],
          labels: [w('The other side'), w('Here')],
          value: _there,
          onChanged: (x) => _put(() => _there = x),
        ),
        FromRow(spot: _from, title: w('You dig here. Tap to change it.'), onChanged: (s) => _put(() => _from = s)),
        YfQuietButton(
          label: w('Look at that point'),
          icon: Ph.mapPin,
          onPage: true,
          onTap: () => Place.open(context, Spot(at: o)),
        ),
      ],
    );
  }
}
