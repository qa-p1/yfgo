import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/net/client.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../core/sheet/covered.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import 'chrome.dart' show FloatingCard, MapChrome;
import 'hands.dart';
import 'layers/layer.dart';
import 'layers/old_maps.dart';
import 'looks/look.dart';
import 'ui/place_row.dart';
import 'yf_map.dart';

/// Two maps with one line between them: this look and another one.
class ComparePage extends ConsumerStatefulWidget {
  const ComparePage({super.key});
  @override
  ConsumerState<ComparePage> createState() => _ComparePageState();
}

class _ComparePageState extends ConsumerState<ComparePage> {
  final _other = MapHands();
  late final MapHands _main = ref.read(mapProvider);
  String _look = 'Satellite';

  /// The right side when it is no look: `old` for the map of [_year], `day` for the pictures of [_day] from space.
  String _then = '';
  int _year = 1947;
  DateTime _day = Clock.now().subtract(const Duration(days: 2));
  final List<VoidCallback> _ends = [];
  List<String> _layers = const [], _sources = const [];
  double _at = 0.5;
  bool _busy = false;
  Timer? _soon;

  @override
  void initState() {
    super.initState();
    if (ref.read(settingsProvider.notifier).get(lookSetting) == _look) _look = 'Calm';
    _other.cam.value = _main.cam.value;
    _main.cam.addListener(_same);
    Covered.now.addListener(_covered);
    _covered();
  }

  /// One day of the earth from space, by NASA. A pixel is 250 m, so it is for snow, smoke and floods, not for houses.
  static Uri daily(DateTime d, int z, int x, int y) => Uri.parse(
    'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/MODIS_Terra_CorrectedReflectance_TrueColor/default/'
    '${d.toIso8601String().substring(0, 10)}/GoogleMapsCompatible_Level9/$z/$y/$x.jpg',
  );

  Future<void> _set(String then) async {
    setState(() => _then = then);
    await _other.removeLayers(_sources, _layers);
    for (final f in _ends) {
      f();
    }
    _ends.clear();
    if (!mounted) return;
    final client = ref.read(clientProvider);
    if (then == 'old') {
      // While the layer of the other map is on, it gives the same pieces.
      if (!ref.read(layersProvider).contains('old')) _ends.add(giveFrom(client, 'old', oldAddress));
      final l = oldStyle(_year);
      _sources = oldSource.keys.toList();
      _layers = [for (final x in l) '${x['id']}'];
      await _other.addLayers(oldSource, l);
    } else if (then == 'day') {
      final d = _day, kind = 'day${d.toIso8601String().substring(0, 10)}';
      _ends.add(giveFrom(client, kind, (z, x, y) => daily(d, z, x, y)));
      _sources = [kind];
      _layers = ['then'];
      await _other.addLayers(
        {kind: pictures(kind, deepest: 9)},
        [
          {'id': 'then', 'type': 'raster', 'source': kind, 'below': 'reach'},
        ],
      );
      if (_other.cam.value case final c? when c.zoom > 11) await _main.fly(c.at, zoom: 9);
    } else {
      _sources = _layers = const [];
    }
  }

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000, 2, 24),
      lastDate: Clock.now(),
    );
    if (d == null || !mounted) return;
    _day = d;
    await _set('day');
  }

  /// The second map lies under the buttons of the map, cut at the line.
  void _lay(double x) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    MapChrome.under.value = IgnorePointer(
      child: ClipRect(
        clipper: _Right(x),
        child: YfMap(hands: _other, look: Look.of(_then.isEmpty ? _look : 'Paper'), still: true, gestures: false),
      ),
    );
  });

  void _covered() => _other.covered.value = Covered.now.value;

  /// The other map looks where the first one looks. Touches go to the first one only.
  Future<void> _same() async {
    if (_busy || !mounted) return;
    _busy = true;
    final c = _main.cam.value;
    if (c != null) await _other.fly(c.at, zoom: c.zoom, bearing: c.bearing, pitch: c.pitch, quick: true);
    _busy = false;
    if (mounted && _main.cam.value != c) await _same();
  }

  @override
  void dispose() {
    _main.cam.removeListener(_same);
    Covered.now.removeListener(_covered);
    for (final f in _ends) {
      f();
    }
    _soon?.cancel();
    // First the map that uses it goes away.
    final other = _other;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      MapChrome.under.value = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => other.dispose());
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, now = ref.watch(setting(lookSetting)), a = ref.watch(amountsProvider);
    final offline = ref.watch(setting(onlyOffline)) || ref.watch(lineProvider) == Line.none;
    return MapPage(
      rest: SheetRest.low,
      onMap: LayoutBuilder(
        builder: (context, box) {
          final x = box.maxWidth * _at;
          _lay(MediaQuery.sizeOf(context).width - box.maxWidth + x);
          return Stack(
            children: [
              Positioned(
                left: x - 1.5,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(color: p.surface),
              ),
              Positioned(
                left: x - 26,
                top: box.maxHeight / 2 - 26,
                child: Semantics(
                  slider: true,
                  label: w('The line between the two maps'),
                  value: '${(_at * 100).round()}%',
                  increasedValue: '${(_at * 100 + 10).round().clamp(5, 95)}%',
                  decreasedValue: '${(_at * 100 - 10).round().clamp(5, 95)}%',
                  onIncrease: () => setState(() => _at = (_at + 0.1).clamp(0.05, 0.95)),
                  onDecrease: () => setState(() => _at = (_at - 0.1).clamp(0.05, 0.95)),
                  child: GestureDetector(
                    onHorizontalDragUpdate: (d) =>
                        setState(() => _at = (_at + d.delta.dx / box.maxWidth).clamp(0.05, 0.95)),
                    child: FloatingCard(
                      radius: 26,
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(color: p.surface, shape: BoxShape.circle),
                        child: Icon(Ph.arrowsHorizontal, color: p.ink),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('Compare two maps')),
          Text(w('Left is your map. Pull the line. On the right:'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      children: [
        YfChips<String>(
          choices: [
            for (final l in Look.all)
              if (l.name != now) YfChoice(l.name, w(l.name)),
            YfChoice(':old', _then == 'old' ? w('The year {y}', {'y': _year}) : w('An old map')),
            YfChoice(':day', _then == 'day' ? a.day(_day.millisecondsSinceEpoch ~/ 1000) : w('A day from space')),
          ],
          value: _then.isEmpty ? _look : ':$_then',
          onChanged: (v) {
            if (v == ':day') {
              _pick();
            } else if (v == ':old') {
              _set('old');
            } else {
              _look = v;
              _set('');
            }
          },
        ),
        if (_then == 'old')
          YfCard(
            child: YfSliderRow(
              label: w('Year'),
              value: _year.toDouble(),
              min: 1700,
              max: Clock.now().year.toDouble(),
              onChanged: (v) {
                setState(() => _year = v.round());
                _soon?.cancel();
                _soon = Timer(const Duration(milliseconds: 200), () => _set('old'));
              },
            ),
          ),
        if (offline && (_then.isNotEmpty || _look == 'Satellite'))
          CalmCard(w('Without the internet only saved pictures are there.'), icon: Ph.cloudSlash)
        else if (_then.isNotEmpty)
          Text(
            _then == 'old' ? 'OpenHistoricalMap' : w('NASA. One dot is 250 m, good for snow, smoke and floods.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}

class _Right extends CustomClipper<Rect> {
  const _Right(this.x);
  final double x;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(x, 0, size.width, size.height);
  @override
  bool shouldReclip(_Right old) => old.x != x;
}
