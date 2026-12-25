import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import 'kinds.dart';
import 'layers/layer.dart';
import 'looks/look.dart';
import 'looks/look_painter.dart';
import 'ui/place_row.dart';
import 'yf_map.dart';

/// How the map looks, what its names say, and what lies over it. Everything is one tap and stays as it was left.
class LayersPage extends ConsumerWidget {
  const LayersPage({super.key});

  /// Groups of places in everyday words, with the kind whose sign stands for them.
  static const groups = {
    'food': ('Food and drink', 'restaurant'),
    'shop': ('Shops', 'supermarket'),
    'move': ('On the move', 'fuel'),
    'sight': ('Sights', 'sight'),
    'park': ('Parks', 'park'),
    'nature': ('Nature', 'peak'),
    'stay': ('Hotels', 'hotel'),
    'fun': ('Going out', 'theatre'),
    'health': ('Health', 'pharmacy'),
    'money': ('Money', 'atm'),
    'faith': ('Faith', 'worship'),
    'public': ('Public', 'library'),
    'body': ('Sport and beauty', 'gym'),
    'help': ('Help', 'toilets'),
    'noise': ('Stops and small things', 'bus_stop'),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, s = ref.read(settingsProvider.notifier);
    final look = ref.watch(setting(lookSetting)), hide = ref.watch(setting(hideSetting));
    final live = ref.read(layersProvider.notifier);
    ref.watch(layersProvider);
    ref.watch(setting(layersOn));
    final offline = ref.watch(setting(onlyOffline)) || ref.watch(lineProvider) == Line.none;
    final words = ref.watch(setting(wordsSetting));
    Widget toggle(IconData icon, String title, Setting<bool> x, [String? detail]) => YfSwitchRow(
      icon: icon,
      title: title,
      detail: detail,
      value: ref.watch(setting(x)),
      onChanged: (v) => s.put(x, v),
    );
    return MapPage(
      head: PageTop(w('How the map looks')),
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final n = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) > 300 ? 4 : 3;
            final side = (box.maxWidth - (n - 1) * 10) / n;
            return Wrap(
              spacing: 10,
              runSpacing: 12,
              children: [
                for (final l in [
                  ...Look.all,
                  if (ref.watch(setting(ownLook)) case final own when own.isNotEmpty) Look.fromJson(own),
                ])
                  SizedBox(
                    width: side,
                    child: _LookTile(look: l, on: l.name == look, onTap: () => s.put(lookSetting, l.name)),
                  ),
              ],
            );
          },
        ),
        if (hasPage(ref, '/make/look'))
          YfQuietButton(
            label: w('Make your own look'),
            icon: Ph.palette,
            onPage: true,
            onTap: () => context.push('/make/look'),
          ),
        RowsCard([
          toggle(Ph.moon, w('Night by itself'), nightByItself, w('When the sun is down, or the app is dark')),
          toggle(Ph.cube, w('Buildings stand up'), threeSetting, w('When you tilt the map')),
          toggle(Ph.eye, w('For eyes that mix up colours'), eyesSetting, w('Lines keep apart without red and green')),
        ]),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text(w('Names'), style: YfType.strong.copyWith(color: p.ink)),
              YfSegmented<String>(
                value: ref.watch(setting(namesSetting)),
                values: const ['mine', 'local', 'both'],
                labels: [Words.languages[Words.language] ?? w('Mine'), w('Local'), w('Both')],
                onChanged: (v) => s.put(namesSetting, v),
              ),
              YfSliderRow(
                label: w('Bigger words'),
                labelWidth: 112,
                value: words * 100,
                min: 100,
                max: 200,
                onChanged: (v) => s.put(wordsSetting, (v / 10).round() / 10),
              ),
            ],
          ),
        ),
        YfSection(w('Layers')),
        ValueListenableBuilder(
          valueListenable: MapLayers.all,
          builder: (context, all, _) => RowsCard([
            for (final l in all) ...[
              YfSwitchRow(
                icon: l.icon,
                title: w(l.title),
                detail: l.online && offline
                    ? w('Needs the internet')
                    : l.detail.isEmpty
                    ? null
                    : w(l.detail),
                value: live.isOn(l),
                onChanged: (v) => live.put(l, v),
              ),
              if (l.control != null && live.isOn(l) && !(l.online && offline)) l.control!(context),
            ],
          ]),
        ),
        YfSection(w('Kinds of places')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final MapEntry(key: g, value: (name, kind)) in groups.entries)
              MapChip(
                icon: Kinds.of(kind).icon,
                label: w(name),
                on: !hide.contains(g),
                onTap: () => s.put(
                  hideSetting,
                  hide.contains(g)
                      ? [
                          for (final x in hide)
                            if (x != g) x,
                        ]
                      : [...hide, g],
                ),
              ),
          ],
        ),
        if (hide.isNotEmpty)
          YfQuietButton(label: w('Show all kinds again'), onPage: true, onTap: () => s.put(hideSetting, const [])),
        RowsCard([
          YfRow(
            icon: Ph.columns,
            title: w('Two maps side by side'),
            detail: w('Pull the line between them'),
            onTap: () => context.push('/map/compare'),
          ),
          YfRow(
            icon: Ph.clockCounterClockwise,
            title: w('Old maps by year'),
            detail: w('Borders and streets of then'),
            onTap: () => context.push('/map/time'),
          ),
          if (hasPage(ref, '/sun'))
            YfRow(
              icon: Ph.sun,
              title: w('Sun and shade'),
              detail: w('Where the shade falls at any hour'),
              onTap: () => context.push('/sun'),
            ),
          YfRow(
            icon: Ph.frameCorners,
            title: w('Save this area'),
            detail: w('For when there is no internet'),
            onTap: () => context.push('/offline/save'),
          ),
          toggle(
            Ph.gauge,
            w('My speed on the map'),
            speedSetting,
            w('While you ride, with the limit where it is known'),
          ),
          toggle(Ph.arrowsVertical, w('Zoom at the right edge'), edgeSetting, w('Slide there with one thumb')),
        ]),
      ],
    );
  }
}

class _LookTile extends StatelessWidget {
  const _LookTile({required this.look, required this.on, required this.onTap});
  final Look look;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return YfPress(
      onTap: onTap,
      radius: 20,
      selected: on,
      label: w(look.name),
      child: ExcludeSemantics(
        child: Column(
          spacing: 6,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: on ? p.accent : p.line, width: on ? 3 : 1),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: CustomPaint(painter: LookPainter(look)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: Text(
                w(look.name),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: YfType.small.copyWith(color: p.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
