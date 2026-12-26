import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import 'near_page.dart' show wideKinds;

/// Draw a circle with a finger and search only inside it.
class DrawSearchPage extends ConsumerStatefulWidget {
  const DrawSearchPage({super.key});
  @override
  ConsumerState<DrawSearchPage> createState() => _DrawSearchPageState();
}

class _DrawSearchPageState extends ConsumerState<DrawSearchPage> with OnMap {
  List<Point> _line = const [];
  bool _drawing = true;
  String _kind = 'cafe';
  List<YfNear>? _found;
  AppFailure? _failure;

  static const _kinds = [
    'cafe',
    'restaurant',
    'park',
    'museum',
    'market',
    'hotel',
    'pharmacy',
    'atm',
    'toilets',
    'sight',
    'fuel',
  ];

  @override
  List<String> get overlays => const ['area', 'pins', 'dots'];

  @override
  void drawOnMap() {
    if (_line.length > 2) hands.shape('area', [_line], filled: 0.12, edge: 3);
    showSpots(hands, [for (final n in _found ?? const <YfNear>[]) Spot.of(n.place)], pins: 20);
  }

  Future<void> _find() async {
    if (_line.length < 3) return;
    try {
      final shape = YfShape.line(points: _line), b = shape.bounds();
      if (b == null) return;
      final mid = ((b.west + b.east) / 2, (b.south + b.north) / 2);
      final kind = _kind, line = _line;
      for (final whole in const [false, true]) {
        final index = await ref.read(areaOnlineProvider).best(mid, whole: whole);
        final l = await index?.near(
          lon: mid.$1,
          lat: mid.$2,
          only: YfFilter(flags: const [], open: false, kinds: _all(kind), shape: shape.toJson()),
          within: metresBetween(mid, (b.west, b.south)) + 50,
          most: 80,
          when: Clock.unix,
        );
        if (!mounted || kind != _kind || !identical(line, _line)) return;
        if (!whole && (l ?? const []).isEmpty) continue;
        setState(() {
          _found = l ?? const [];
          _failure = null;
        });
        redraw();
      }
    } on Object catch (e) {
      if (mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  static List<String> _all(String k) => wideKinds[k] ?? [k];

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), me = ref.watch(meProvider.select((m) => m.at)), l = _found;
    return MapPage(
      onMap: _drawing
          ? FingerLine(
              map: hands,
              onMove: (line) => line.length > 2 ? hands.shape('area', [line], filled: 0.12, edge: 3) : null,
              onLine: (line) {
                _line = line;
                redraw();
                setState(() => _drawing = false);
                _find();
              },
            )
          : null,
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(w('Draw where to look')),
          Text(
            _drawing
                ? w('Draw around a part of the map with your finger.')
                : l == null
                ? w('Looking inside your line.')
                : wn(l.length, '{n} inside your line', '{n} inside your line'),
            style: YfType.body.copyWith(color: context.yf.inkSoft),
          ),
          SizedBox(
            height: YfSize.minTap,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: _kinds.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => MapChip(
                icon: Kinds.of(_kinds[i]).icon,
                label: Kinds.of(_kinds[i]).title,
                on: _kinds[i] == _kind,
                onTap: () {
                  setState(() {
                    _kind = _kinds[i];
                    if (_line.isNotEmpty) _found = null;
                  });
                  _find();
                },
              ),
            ),
          ),
        ],
      ),
      children: [
        if (_failure != null) CalmCard(_failure!.say, icon: Ph.info),
        if (l != null && l.isEmpty)
          CalmCard(
            w('None of these inside your line.'),
            icon: Ph.scribble,
            detail: w('Try another kind, or draw wider.'),
          ),
        if (l != null && l.isNotEmpty)
          RowsCard([
            for (final n in l)
              PlaceRow(
                Spot.of(n.place),
                metres: me == null ? null : metresBetween(me, (n.place.lon, n.place.lat)),
                onTap: () => Place.open(context, Spot.of(n.place)),
              ),
          ]),
        if (!_drawing)
          YfQuietButton(
            icon: Ph.scribble,
            label: w('Draw again'),
            onPage: true,
            onTap: () {
              setState(() {
                _drawing = true;
                _line = const [];
                _found = null;
              });
              hands.wipe(overlays);
            },
          ),
        if (_line.length > 2) PlainRow.underText(context, w('{area} of map', {'area': a.area(ringArea(_line))})),
      ],
    );
  }
}
