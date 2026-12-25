import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/area.dart';
import '../core/bridge/api/view.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/sizes.dart';

/// Lifts a country and puts it down elsewhere, as large as it really is: flat maps make what lies near the poles too large.
class SizePage extends ConsumerStatefulWidget {
  const SizePage({super.key});
  @override
  ConsumerState<SizePage> createState() => _SizePageState();
}

class _SizePageState extends ConsumerState<SizePage> with OnMap {
  final _words = TextEditingController();
  List<YfLand> _found = const [];
  YfLand? _land;
  List<List<Point>> _rings = const [];
  Point? _at;
  double _turn = 0;

  @override
  void initState() {
    super.initState();
    _pick('IN');
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  List<String> get overlays => const ['area'];

  Future<void> _pick(String code) async {
    final lands = await ref.read(landsProvider.future);
    if (!mounted) return;
    final shape = await lands.shape(code: code);
    final l = await lands.list(language: Words.language, country: code.contains('-') ? code.split('-').first : null);
    final land = l.where((x) => x.code == code).firstOrNull;
    if (shape == null || land == null) return;
    final rings = [
      for (final r in shape.rings())
        // Small islands cost a lot and say nothing at this size.
        if (r.length > 12) await yfSimplify(line: r, off: 2500),
    ];
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _land = land;
      _rings = rings;
      _at = yfMiddle(rings: rings);
      _turn = 0;
      _found = const [];
      _words.clear();
    });
    redraw();
    hands.fit([for (final r in rings) ...r]);
  }

  Future<void> _find(String text) async {
    final lands = await ref.read(landsProvider.future);
    final l = text.trim().isEmpty ? const <YfLand>[] : await lands.find(words: text, language: Words.language, most: 8);
    if (mounted && text == _words.text) setState(() => _found = l);
  }

  @override
  bool onMapTap(MapTap tap) {
    setState(() => _at = tap.at);
    redraw();
    return true;
  }

  @override
  void drawOnMap() {
    final at = _at;
    if (at == null || _rings.isEmpty) return;
    hands.put(
      'area',
      collection([
        // Each island is its own shape. As one shape the map would fill the sea between them.
        for (final r in yfMoved(rings: _rings, lon: at.$1, lat: at.$2, turn: _turn))
          shapeOf([r], const {'o': 0.3, 'edge': 2.5}),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), land = _land;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('True size')),
          Text(
            land == null ? '' : '${land.name}, ${a.area(land.km2 * 1e6)}',
            style: YfType.strong.copyWith(color: p.ink),
          ),
          Text(
            w('Tap anywhere on the map, and it moves there in its real size.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      children: [
        YfField(
          controller: _words,
          hint: w('Another country or state'),
          icon: Ph.magnifyingGlass,
          onPage: true,
          onChanged: _find,
          onSubmitted: (_) => _found.isEmpty ? null : _pick(_found.first.code),
        ),
        if (_found.isNotEmpty)
          YfCard.rows([
            for (final l in _found)
              YfRow(icon: Ph.globe, title: l.name, detail: a.area(l.km2 * 1e6), onTap: () => _pick(l.code)),
          ]),
        YfCard(
          child: YfSliderRow(
            label: w('Turn it'),
            value: _turn,
            max: 360,
            unit: '°',
            onChanged: (x) {
              setState(() => _turn = x);
              redraw();
            },
          ),
        ),
        YfChips<String>(
          value: land?.code,
          choices: [
            for (final (c, n) in const [
              ('IN', 'India'),
              ('GL', 'Greenland'),
              ('AU', 'Australia'),
              ('US', 'United States'),
              ('GB', 'United Kingdom'),
              ('JP', 'Japan'),
            ])
              YfChoice(c, w(n)),
          ],
          onChanged: _pick,
        ),
      ],
    );
  }
}
