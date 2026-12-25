import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/open.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/looks/look.dart';
import '../map/looks/own.dart';
import '../map/yf_map.dart';
import 'parts.dart';

/// Three colours, or a photo, and the map is made from them. The map behind the page shows it at once.
class OwnLookPage extends ConsumerStatefulWidget {
  const OwnLookPage({super.key});
  @override
  ConsumerState<OwnLookPage> createState() => _OwnLookPageState();
}

class _OwnLookPageState extends ConsumerState<OwnLookPage> {
  late final PageLook _page = ref.read(pageLook.notifier);
  late Color _land, _water, _road;
  int _which = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final own = ref.read(settingsProvider.notifier).get(ownLook);
    final l = own.isEmpty ? Look.paper : Look.fromJson(own);
    _land = colourOf(l.land);
    _water = colourOf(l.water);
    _road = colourOf(l.road);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _put();
      _page.set('Own');
    });
  }

  @override
  void dispose() {
    Future.microtask(() => _page.set(''));
    super.dispose();
  }

  void _put() =>
      ref.read(settingsProvider.notifier).put(ownLook, lookOf(land: _land, water: _water, road: _road).toJson());

  Color get _now => [_land, _water, _road][_which];
  void _set(Color c) {
    setState(() {
      if (_which == 0) _land = c;
      if (_which == 1) _water = c;
      if (_which == 2) _road = c;
    });
  }

  Future<void> _photo() async {
    final path = await fromDevice(
      context,
      () async => (await FilePicker.pickFiles(type: FileType.image)).firstOrNull?.path,
    );
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final b = await ui.ImmutableBuffer.fromFilePath(path);
      final codec = await ui.instantiateImageCodecFromBuffer(b, targetWidth: 96);
      final i = (await codec.getNextFrame()).image,
          data = await i.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      i.dispose();
      codec.dispose();
      final l = coloursIn(Uint8List.sublistView(data!));
      if (!mounted) return;
      setState(() {
        _land = l.land;
        _water = l.water;
        _road = l.road;
      });
      _put();
    } on Object {
      if (mounted) showYfToast(context, w('This picture cannot be read.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, h = HSLColor.fromColor(_now);
    Widget slide(String label, double v, double max, HSLColor Function(double) to, String Function(double) say) =>
        Slide(
          label: label,
          value: v,
          min: 0,
          max: max,
          say: say,
          onChanged: (x) => _set(to(x).toColor()),
          onDone: (_) => _put(),
        );
    String share(double v) => '${(v * 100).round()}%';
    return MapPage(
      head: PageTop(w('Your own look')),
      bottom: YfPrimaryButton(
        label: w('Use it for my map'),
        icon: Ph.check,
        onTap: () {
          _put();
          ref.read(settingsProvider.notifier).put(lookSetting, 'Own');
          showYfToast(context, w('This is your map now.'));
        },
      ),
      children: [
        Row(
          spacing: 8,
          children: [
            for (final (i, (name, c)) in [(w('Land'), _land), (w('Water'), _water), (w('Roads'), _road)].indexed)
              Expanded(
                child: Semantics(
                  selected: _which == i,
                  child: YfPress(
                    onTap: () => setState(() => _which = i),
                    label: name,
                    radius: YfRadii.card,
                    child: Container(
                      height: 84,
                      alignment: Alignment.bottomLeft,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(YfRadii.card),
                        border: Border.all(color: _which == i ? p.ink : p.line, width: _which == i ? 2.5 : 1),
                      ),
                      child: Text(name, style: YfType.strong.copyWith(color: readableOn(c))),
                    ),
                  ),
                ),
              ),
          ],
        ),
        slide(w('Colour'), h.hue, 360, h.withHue, (v) => '${v.round()}°'),
        slide(w('Strong'), h.saturation, 1, h.withSaturation, share),
        slide(w('Light'), h.lightness, 1, h.withLightness, share),
        YfQuietButton(
          label: _busy ? w('Looking at the photo …') : w('Take the colours of a photo'),
          icon: Ph.image,
          onPage: true,
          onTap: _busy ? null : _photo,
        ),
        Text(
          w('All other colours are made from these three, and words always stay easy to read.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
