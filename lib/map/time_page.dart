import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/net/line.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'layers/layer.dart';
import 'layers/old_maps.dart';
import 'ui/place_row.dart';

/// Pull the year, and the map shows the borders, streets and names of then.
class TimePage extends ConsumerStatefulWidget {
  const TimePage({super.key});
  @override
  ConsumerState<TimePage> createState() => _TimePageState();
}

class _TimePageState extends ConsumerState<TimePage> {
  static final int _now = Clock.now().year;
  late int _year = ref.read(oldYear);
  Timer? _soon;
  bool _was = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = ref.read(layersProvider.notifier);
      _was = l.isOn(oldMaps);
      l.put(oldMaps, true);
    });
  }

  @override
  void deactivate() {
    // It goes with the page, unless it was on before.
    if (!_was) {
      final l = ref.read(layersProvider.notifier);
      Future.microtask(() => l.put(oldMaps, false));
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  void _go(int y) {
    setState(() => _year = y.clamp(1000, _now));
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 120), () => ref.read(oldYear.notifier).put(_year));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    final offline = ref.watch(setting(onlyOffline)) || ref.watch(lineProvider) == Line.none;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Old maps')),
          Semantics(
            liveRegion: true,
            child: Text('$_year', style: YfType.display.copyWith(color: p.ink)),
          ),
        ],
      ),
      children: [
        if (offline)
          CalmCard(w('Old maps come from the internet.'), icon: Ph.cloudSlash)
        else ...[
          YfCard(
            child: Column(
              children: [
                Slider(
                  value: _year.toDouble(),
                  min: 1700,
                  max: _now.toDouble(),
                  semanticFormatterCallback: (v) => '${v.round()}',
                  onChanged: (v) => _go(v.round()),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    YfIconButton(icon: Ph.minus, label: w('A year earlier'), onTap: () => _go(_year - 1)),
                    YfIconButton(icon: Ph.plus, label: w('A year later'), onTap: () => _go(_year + 1)),
                  ],
                ),
              ],
            ),
          ),
          YfChips<int>(
            choices: [
              for (final y in const [1800, 1858, 1900, 1914, 1947, 1970, 1991]) YfChoice(y, '$y'),
            ],
            value: _year,
            onChanged: _go,
          ),
          CalmCard(
            w('Drawn by people from old maps. Some places have much, others nothing yet.'),
            icon: Ph.clockCounterClockwise,
            detail: 'OpenHistoricalMap',
          ),
        ],
      ],
    );
  }
}
