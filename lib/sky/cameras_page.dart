import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/errors.dart';
import '../core/keys.dart';
import '../core/location.dart';
import '../core/net/client.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/ui/net_picture.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'keyed.dart';

/// How it looks there now: cameras around the middle of the map.
class CamerasPage extends ConsumerStatefulWidget {
  const CamerasPage({super.key});
  @override
  ConsumerState<CamerasPage> createState() => _CamerasPageState();
}

class _CamerasPageState extends ConsumerState<CamerasPage> with OnMap {
  late Point _at = _near(ref.read(meProvider).at ?? hands.middle);
  List<SkyCamera> _all = const [];

  static Point _near(Point p) => ((p.$1 * 20).round() / 20, (p.$2 * 20).round() / 20);

  @override
  void drawOnMap() =>
      hands.mark([for (final (i, c) in _all.indexed) Pin(c.at, icon: 'viewpoint', text: c.title, id: 'cam$i')]);

  @override
  Widget build(BuildContext context) {
    final p = context.yf, key = ref.watch(setting(camerasKey)), a = ref.watch(amountsProvider);
    final l = ref.watch(camerasProvider(_at));
    ref.listen(camerasProvider(_at), (_, n) {
      if (n.value == null || !mounted) return;
      _all = n.value!;
      redraw();
      if (_all.isNotEmpty) aim(() => hands.fit([_at, for (final c in _all.take(8)) c.at], most: 13).ignore());
    });
    return MapPage(
      head: PageTop(w('Cameras now')),
      children: [
        if (key.isEmpty)
          CalmCard(
            w('This needs a free key of Windy.'),
            icon: Ph.key,
            detail: w('It takes a minute, and then thousands of cameras show how it looks there now.'),
            action: w('Add a key'),
            onAction: () => context.push('/keys'),
          )
        else ...[
          YfQuietButton(
            label: w('Look where the map is'),
            icon: Ph.mapTrifold,
            onPage: true,
            onTap: () => setState(() => _at = _near(hands.middle)),
          ),
          ...l.when(
            loading: () => const [RowsComing(rows: 3)],
            error: (e, _) => [
              CalmCard(
                w(AppFailure.of(e).say),
                icon: Ph.cloudSlash,
                action: w('Try again'),
                onAction: () => ref.invalidate(camerasProvider(_at)),
              ),
            ],
            data: (l) => [
              if (l.isEmpty) CalmCard(w('No camera within 50 km.'), icon: Ph.videoCamera),
              for (final c in l)
                YfPress(
                  radius: YfRadii.card,
                  color: p.surface,
                  label: c.title,
                  onTap: () => openOut(context, c.page),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ClipRRect(
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(YfRadii.card)),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: NetPicture(c.picture, label: c.title, why: Why.sky, fit: BoxFit.contain),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text(c.title, style: YfType.strong.copyWith(color: p.ink)),
                            Text(
                              [
                                a.way(metresBetween(_at, c.at)),
                                if (c.when > 0) w('at {hour}', {'hour': a.hour(c.when)}),
                              ].join(', '),
                              style: YfType.caption.copyWith(color: p.inkSoft),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (l.isNotEmpty) Text('Webcams provided by windy.com', style: YfType.caption.copyWith(color: p.inkSoft)),
            ],
          ),
        ],
      ],
    );
  }
}
