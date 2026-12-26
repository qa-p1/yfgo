import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/view.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/net/client.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/sure.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/buildings.dart';
import '../world/files.dart';
import '../world/heights.dart';
import '../world/drawing.dart';
import 'parts.dart';

/// A piece of the city as a solid thing for a 3D printer.
class CityPage extends ConsumerStatefulWidget {
  const CityPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<CityPage> createState() => _CityPageState();
}

class _CityPageState extends ConsumerState<CityPage> with OnMap {
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  double _metres = 800, _side = 150, _higher = 1;
  bool _hills = true;
  String? _busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _look() : null);
  }

  void _look() {
    redraw();
    hands.fly(_at, zoom: _metres > 1500 ? 14 : (_metres > 700 ? 15 : 16), pitch: 58, bearing: -20);
  }

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    final b = boxAround(_at, _metres, 1);
    hands.put(
      'area',
      collection([
        shapeOf(
          [
            [(b.west, b.south), (b.east, b.south), (b.east, b.north), (b.west, b.north)],
          ],
          const {'o': 0.12, 'edge': 2.5},
        ),
      ]),
    );
  }

  @override
  bool onMapTap(MapTap tap) {
    setState(() => _at = tap.at);
    redraw();
    return true;
  }

  Future<void> _make({required bool plain}) async {
    final b = boxAround(_at, _metres, 1), client = ref.read(clientProvider), heights = ref.sure(heightsProvider.future);
    final name = (widget.spot?.title ?? 'yfgo city').replaceAll(RegExp(r'[^\w\- ]', unicode: true), '');
    setState(() => _busy = w('Loading the buildings …'));
    try {
      final box = (b.west, b.south, b.east, b.north);
      final pieces = await bringPieces(piecesIn(box, buildingsZoom, most: 36), buildingsZoom);
      if (pieces.isEmpty)
        throw AppFailure('no-map', w('The buildings here could not be loaded. Try again with internet.'));
      final wish = YfModelWish(side: _side, plate: 2, higher: _higher);
      YfModel? m;
      if (_hills) {
        try {
          final h = await heights;
          for (final p in await h.missing(
            line: [(b.west, b.south), (b.east, b.north), (b.west, b.north), (b.east, b.south)],
          )) {
            final x = await loadHeight(client, p.z, p.x, p.y);
            if (x != null) await h.give(z: p.z, x: p.x, y: p.y, picture: x);
          }
          m = await h.city(bounds: b, pieces: pieces, wish: wish);
        } on Object catch (e) {
          // Without heights the ground is flat, which is said below.
          Log.warn('city', e);
        }
      }
      m ??= await YfModel.flat(bounds: b, pieces: pieces, wish: wish);
      if (mounted) setState(() => _busy = w('Making the model …'));
      final Uint8List bytes = plain ? await m.stl() : await m.threeMf(name: name);
      await shareFile('$name.${plain ? 'stl' : '3mf'}', bytes);
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), busy = _busy != null;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('City to print')),
          Text(_busy ?? w('Tap the map to choose the middle.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPrimaryButton(
              label: '3MF',
              icon: Ph.cube,
              busy: busy,
              onTap: busy ? null : () => _make(plain: false),
            ),
          ),
          Expanded(
            child: YfQuietButton(
              label: 'STL',
              icon: Ph.cube,
              onPage: true,
              onTap: busy ? null : () => _make(plain: true),
            ),
          ),
        ],
      ),
      children: [
        YfChips<double>(
          value: _metres,
          choices: [
            for (final m in const [400.0, 800.0, 1500.0, 2500.0]) YfChoice(m, a.way(m)),
          ],
          onChanged: (m) {
            setState(() => _metres = m);
            _look();
          },
        ),
        Slide(
          label: w('Side of the model'),
          value: _side,
          min: 60,
          max: 300,
          say: (v) => '${v.round()} mm',
          onChanged: (v) => setState(() => _side = v),
        ),
        Slide(
          label: w('Taller than real'),
          value: _higher,
          min: 1,
          max: 3,
          say: (v) => '${a.number(v, 1)} x',
          onChanged: (v) => setState(() => _higher = v),
        ),
        YfCard.rows([
          YfSwitchRow(
            icon: Ph.mountains,
            title: w('With the hills'),
            detail: w('Off: the ground is flat'),
            value: _hills,
            onChanged: (x) => setState(() => _hills = x),
          ),
        ]),
        Text(
          w('One house is {n} mm high in it. Buildings without a height in the map become one floor.', {
            'n': a.number(8 / _metres * _side * _higher, 1),
          }),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
