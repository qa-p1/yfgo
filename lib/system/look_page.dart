import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/colours.dart';
import '../core/words/words.dart';
import '../map/ui/place_row.dart';

/// "Colours and icon". A tap changes the whole app at once, also the way on the map behind the page.
class LookPage extends ConsumerWidget {
  const LookPage({super.key});

  static const _about = {
    'Black and white': 'The colours of yfgo: the map is the only colour',
    'Coral': 'Warm and loud',
    'Leaf': 'Calm and green',
    'Lime': 'Dark with one bright colour',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, s = ref.read(settingsProvider.notifier);
    final colour = ref.watch(setting(colourSetting)), theme = ref.watch(setting(themeSetting));
    return MapPage(
      head: PageTop(w('Colours and icon')),
      children: [
        Row(
          spacing: 8,
          children: [
            for (final name in colourNames)
              Expanded(
                child: Semantics(
                  selected: colour == name,
                  child: YfPress(
                    onTap: () => s.put(colourSetting, name),
                    label: w(name),
                    radius: 20,
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: colour == name ? p.ink : p.line, width: colour == name ? 2.5 : 1),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: CustomPaint(painter: _Halves(coloursOf(name))),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        CalmCard(w(colourNames.contains(colour) ? colour : colourNames.first), detail: w(_about[colour] ?? '')),
        YfSection(w('Light or dark')),
        YfSegmented<String>(
          values: const ['system', 'light', 'dark'],
          labels: [w('By itself'), w('Light'), w('Dark')],
          value: theme,
          onChanged: (v) => s.put(themeSetting, v),
        ),
        Text(
          theme == 'system'
              ? w('Like your device, and dark after sunset together with the map.')
              : w('It stays like this, day and night.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
        if (hasPage(ref, '/layers'))
          RowsCard([
            PlainRow(
              lead: const YfBadge(Ph.stack),
              title: PlainRow.titleText(context, w('How the map looks')),
              onTap: () => context.push('/layers'),
            ),
          ]),
      ],
    );
  }
}

/// The colour on a light page and on a dark one, with a way across.
class _Halves extends CustomPainter {
  const _Halves(this.both);
  final (YfPalette, YfPalette) both;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = both.$1.bg)
      ..drawPath(
        Path()
          ..moveTo(w, 0)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        Paint()..color = both.$2.bg,
      );
    Paint line(YfPalette p) => Paint()
      ..color = p.accent
      ..strokeWidth = w * 0.16
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(Offset(w * 0.2, h * 0.5), Offset(w * 0.5, h * 0.2), line(both.$1))
      ..drawLine(Offset(w * 0.5, h * 0.8), Offset(w * 0.8, h * 0.5), line(both.$2));
  }

  @override
  bool shouldRepaint(_Halves old) => old.both != both;
}
