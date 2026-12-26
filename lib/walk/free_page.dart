import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import '../world/ways.dart';

/// Without a step: for wheels, prams, suitcases and bad knees. The own limits of every walk, and what is known to be free of
/// steps around here.
class FreePage extends ConsumerStatefulWidget {
  const FreePage({super.key});
  @override
  ConsumerState<FreePage> createState() => _FreePageState();
}

class _FreePageState extends ConsumerState<FreePage> with OnMap {
  static const _kinds = {
    'toilets': ['toilets'],
    'metro': ['metro', 'metro_gate', 'train', 'tram', 'bus_station'],
    'restaurant': ['restaurant', 'cafe', 'fast_food', 'bakery', 'ice_cream', 'tea'],
    'pharmacy': ['pharmacy', 'hospital', 'clinic', 'doctor', 'dentist'],
    'sight': ['sight', 'museum', 'monument', 'park', 'garden', 'gallery', 'theatre', 'cinema'],
    'mall': ['mall', 'supermarket', 'market', 'convenience', 'clothes'],
  };
  String _kind = 'toilets';
  List<(Spot, double)>? _free;
  int _all = 0;

  @override
  void initState() {
    super.initState();
    _look();
  }

  Point get _at => ref.read(meProvider).at ?? hands.middle;

  Future<void> _look() async {
    final kind = _kind, at = _at;
    Future<List<YfNear>> near(YfIndex i, List<String> flags) => i.near(
      lon: at.$1,
      lat: at.$2,
      only: YfFilter(flags: flags, open: false, kinds: _kinds[kind]!),
      within: 2500,
      most: 400,
      when: Clock.unix,
    );
    await for (final index in ref.read(areaOnlineProvider).growing(at)) {
      final free = index == null ? const <YfNear>[] : await near(index, const ['wheelchair']);
      final all = index == null ? 0 : (await near(index, const [])).length;
      if (!mounted || kind != _kind) return;
      setState(() {
        _free = [for (final n in free) (Spot.of(n.place), n.metres)];
        _all = all;
      });
      redraw();
    }
  }

  @override
  void drawOnMap() {
    final l = [for (final (s, _) in _free ?? const <(Spot, double)>[]) s];
    if (l.isEmpty) return hands.wipe(overlays);
    showSpots(hands, l);
    hands.fit([_at, for (final s in l.take(8)) s.at], most: 16);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, s = ref.read(settingsProvider.notifier), l = _free;
    final wheels = ref.watch(setting(wheelsSetting)), steep = ref.watch(setting(steepestSetting));
    final unknown = _all - (l?.length ?? 0);
    return MapPage(
      head: PageTop(w('Step free')),
      children: [
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              YfSwitchRow(
                icon: Ph.wheelchairMotion,
                title: w('Every walk without stairs'),
                detail: w('Also without high kerbs and narrow or rough paths, where the map knows them'),
                value: wheels,
                onChanged: (x) => s.put(wheelsSetting, x),
              ),
              if (wheels) ...[
                Text(w('The steepest that is fine for you'), style: YfType.caption.copyWith(color: p.inkSoft)),
                YfChips<double>(
                  inCard: true,
                  value: steep,
                  choices: [
                    for (final x in const [4.0, 6.0, 8.0, 12.0, 20.0]) YfChoice(x, '${x.round()}%'),
                  ],
                  onChanged: (x) => s.put(steepestSetting, x),
                ),
                Text(
                  w('A ramp made for wheels has 6%. A chair with a motor climbs 12% or more.'),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
              ],
            ],
          ),
        ),
        YfSection(w('Without a step near you')),
        YfChips<String>(
          value: _kind,
          choices: [
            YfChoice('toilets', w('Toilets'), icon: Kinds.of('toilets').icon),
            YfChoice('metro', w('Stations'), icon: Kinds.of('metro').icon),
            YfChoice('restaurant', w('Food'), icon: Kinds.of('restaurant').icon),
            YfChoice('pharmacy', w('Health'), icon: Kinds.of('pharmacy').icon),
            YfChoice('sight', w('Sights'), icon: Kinds.of('sight').icon),
            YfChoice('mall', w('Shops'), icon: Kinds.of('mall').icon),
          ],
          onChanged: (x) {
            setState(() {
              _kind = x;
              _free = null;
            });
            _look();
          },
        ),
        if (l == null)
          const RowsComing()
        else ...[
          if (l.isNotEmpty)
            RowsCard([
              for (final (x, metres) in l.take(20)) PlaceRow(x, metres: metres, onTap: () => Place.open(context, x)),
            ]),
          Text(
            _all == 0
                ? w('Nothing of this kind is on the map within 2.5 km.')
                : unknown == 0
                ? w('All of them are known to be free of steps.')
                : l.isEmpty
                ? wn(
                    unknown,
                    'There is {n} within 2.5 km, and nobody wrote down whether it has a step.',
                    'There are {n} within 2.5 km, and nobody wrote down whether they have steps.',
                  )
                : wn(
                    unknown,
                    'For {n} more nobody wrote down whether it has a step, or it has one.',
                    'For {n} more nobody wrote down whether they have steps, or they have some.',
                  ),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }
}
