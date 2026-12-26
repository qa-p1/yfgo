import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/leave.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/regions.dart';
import 'along.dart';
import 'search.dart';

/// Fuel, food or a toilet on the way, sorted by the minutes it really adds. Directions and guidance open it with the way that is
/// left, and get back the place that becomes a stop.
class AlongPage extends ConsumerStatefulWidget {
  const AlongPage({super.key, required this.ask});
  final AlongAsk ask;
  @override
  ConsumerState<AlongPage> createState() => _AlongPageState();
}

const alongKinds = [
  'fuel',
  'restaurant',
  'cafe',
  'toilets',
  'atm',
  'pharmacy',
  'charging',
  'supermarket',
  'parking',
  'hotel',
];

class _AlongPageState extends ConsumerState<AlongPage> with OnMap {
  final _run = Latest();
  late String _kind = widget.ask.kind;
  List<AlongHit>? _found;
  AppFailure? _failure;

  @override
  List<String> get overlays => const ['pins', 'dots', 'route'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _run.stop();
    super.dispose();
  }

  Future<void> _ask() async {
    final kind = _kind;
    setState(() {
      _found = null;
      _failure = null;
    });
    try {
      final e = await ref.read(engineProvider.future);
      final l = await _run(
        (stop) => alongWay(
          e,
          line: widget.ask.line,
          to: widget.ask.to,
          by: widget.ask.by,
          only: YfFilter(
            flags: const [],
            open: false,
            kinds: switch (kind) {
              'restaurant' => const ['restaurant', 'fast_food'],
              'atm' => const ['atm', 'bank'],
              _ => [kind],
            },
          ),
          stop: stop,
        ),
      );
      if (!mounted) return;
      setState(() => _found = l);
      redraw();
      if (l.isNotEmpty) {
        final near = [widget.ask.line.first, for (final h in l.take(6)) (h.place.lon, h.place.lat)];
        aim(() => hands.fit(near).ignore());
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() {
    hands.line('route', widget.ask.line);
    showSpots(hands, [for (final h in _found ?? const <AlongHit>[]) Spot.of(h.place)]);
  }

  @override
  Widget build(BuildContext context) {
    final a = ref.watch(amountsProvider), l = _found;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(w('On the way')),
          SizedBox(
            height: YfSize.minTap,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: alongKinds.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => MapChip(
                icon: Kinds.of(alongKinds[i]).icon,
                label: Kinds.of(alongKinds[i]).title,
                on: alongKinds[i] == _kind,
                onTap: () {
                  _kind = alongKinds[i];
                  _ask();
                },
              ),
            ),
          ),
        ],
      ),
      children: [
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.info, action: w('Try again'), onAction: _ask)
        else if (l == null)
          const RowsComing(rows: 4)
        else if (l.isEmpty)
          CalmCard(w('None of these on this way.'), icon: Kinds.of(_kind).icon)
        else
          RowsCard([
            for (final h in l)
              PlaceRow(
                Spot.of(h.place),
                metres: h.metres,
                trailing: Text(
                  h.adds < 45 ? w('On the way') : '+${a.time(h.adds)}',
                  style: YfType.strong.copyWith(color: context.yf.ink, fontSize: 14),
                ),
                onTap: () => widget.ask.pick ? leave(context, Spot.of(h.place)) : Place.open(context, Spot.of(h.place)),
              ),
          ]),
        if (l != null && l.isNotEmpty)
          PlainRow.underText(
            context,
            w('Minutes that each stop adds, by two real ways: there, and on from there.'),
            lines: 2,
          ),
      ],
    );
  }
}
