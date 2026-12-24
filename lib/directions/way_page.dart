import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import '../world/ways.dart';
import 'heights_card.dart';
import 'steps_card.dart';
import 'way_on_map.dart';
import 'ways_view.dart';

/// A way that is made already: a round trip, a heart, a line from a file. With Start, heights and steps.
class WayPage extends ConsumerStatefulWidget {
  const WayPage({super.key, required this.way, this.title = ''});
  final Way way;
  final String title;
  @override
  ConsumerState<WayPage> createState() => _WayPageState();
}

class _WayPageState extends ConsumerState<WayPage> {
  late final MapHands _map = ref.read(mapProvider);

  bool get _round => metresBetween(widget.way.line.first, widget.way.line.last) < 60;
  Spot get _end => Spot(
    at: widget.way.line.last,
    name: _round ? w('Back where you started') : (widget.title.isEmpty ? w('The end of the way') : widget.title),
    source: 'you',
  );

  void _draw() {
    if (!mounted) return;
    drawWays(_map, context.yf, way: widget.way, to: _end);
    _map.fit(widget.way.line);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
  }

  @override
  void dispose() {
    _map.wipe(['route', 'alts', 'dots', 'pins', 'lines']);
    super.dispose();
  }

  Future<void> _start() async {
    if (ref.read(meProvider).no != NoHere.none) await ref.read(meProvider.notifier).ask();
    if (!mounted) return;
    await context.push(
      '/guide',
      extra: Going(way: widget.way, to: _end, home: _round),
    );
    _draw();
  }

  @override
  Widget build(BuildContext context) {
    final way = widget.way, m = ref.watch(amountsProvider);
    final title = widget.title.isEmpty ? w('Your way') : widget.title;
    return MapPage(
      head: PageTop(
        title,
        actions: [
          YfIconButton(
            icon: Ph.export,
            label: w('Send or save'),
            onTap: () => context.push('/directions/files', extra: (way, title)),
          ),
        ],
      ),
      bottom: YfPrimaryButton(
        label: w('Start'),
        icon: PhFill.navigationArrow,
        trailing: m.way(way.metres),
        onTap: _start,
      ),
      children: [
        WayCard(way: way, on: true, onTap: _draw, name: title),
        HeightsCard(way: way),
        StepsCard(way: way),
      ],
    );
  }
}
