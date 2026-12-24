import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/view.dart';
import '../core/entries.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/words/words.dart';
import '../map/finger.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import '../world/ways.dart';
import 'trip.dart';

/// What a way keeps off: tolls, motorways and so on for all trips, and areas that are drawn with a finger.
class AvoidPage extends ConsumerStatefulWidget {
  const AvoidPage({super.key, this.trip});

  /// The trip that it is opened from. Without one it is a page of settings.
  final TripKey? trip;
  @override
  ConsumerState<AvoidPage> createState() => _AvoidPageState();
}

class _AvoidPageState extends ConsumerState<AvoidPage> {
  bool _drawing = false;
  late final MapHands _map = ref.read(mapProvider);
  final _sheet = MapSheetController()..rest.value = SheetRest.half;

  static const _all = [
    ('tolls', 'Toll roads', Ph.money),
    ('motorways', 'Motorways', Ph.roadHorizon),
    ('ferries', 'Ferries', Ph.boat),
    ('tunnels', 'Tunnels', Ph.bridge),
    ('unpaved', 'Unpaved roads', Ph.path),
    ('uTurns', 'U turns', Ph.arrowUUpLeft),
    ('steep', 'Steep hills', Ph.mountains),
  ];

  List<List<Point>> get _areas => readAreas(ref.read(settingsProvider.notifier).get(keptAreas));

  void _put(List<List<Point>> l) {
    ref.read(settingsProvider.notifier).put(keptAreas, [
      for (final a in l)
        [
          for (final p in a) [p.$1, p.$2],
        ],
    ]);
    _show();
    _again();
  }

  void _again() {
    if (widget.trip case final t?) ref.read(tripProvider(t).notifier).find();
  }

  void _show() => _map.put(
    'area',
    collection([
      for (final a in _areas)
        if (a.length > 2) shapeOf([a], {'o': 0.2}),
    ]),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _show() : null);
  }

  @override
  void dispose() {
    _map.wipe(['area', 'lines']);
    _sheet.dispose();
    super.dispose();
  }

  Future<void> _drawn(List<Point> line) async {
    _map.wipe(['lines']);
    setState(() => _drawing = false);
    _sheet.go(SheetRest.half);
    if (line.length < 6) {
      showYfToast(context, w('Draw a line around the area.'));
      return;
    }
    // A finger shakes. 15 m less detail is not seen and is quicker to go around.
    final area = await yfSimplify(line: line, off: 15);
    if (mounted) _put([..._areas, area]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, on = ref.watch(setting(avoidSetting));
    final areas = readAreas(ref.watch(setting(keptAreas)));
    // Kept alive while this page lies over it.
    if (widget.trip case final t?) ref.watch(tripProvider(t));
    return MapPage(
      controller: _sheet,
      onMap: _drawing ? FingerLine(map: _map, onMove: (l) => _map.line('lines', l, width: 5), onLine: _drawn) : null,
      head: PageTop(w('Avoid')),
      children: [
        YfCard.rows([
          for (final (id, name, icon) in _all)
            YfSwitchRow(
              icon: icon,
              title: w(name),
              value: on.contains(id),
              onChanged: (v) {
                ref.read(settingsProvider.notifier).put(avoidSetting, [
                  for (final x in on)
                    if (x != id) x,
                  if (v) id,
                ]);
                _again();
              },
            ),
        ]),
        if (_drawing)
          YfCard(
            child: Row(
              spacing: 12,
              children: [
                Icon(Ph.scribble, color: p.accentText),
                Expanded(
                  child: Text(w('Draw around it with a finger.'), style: YfType.strong.copyWith(color: p.ink)),
                ),
                YfIconButton(icon: Ph.x, label: w('Stop drawing'), onTap: () => setState(() => _drawing = false)),
              ],
            ),
          )
        else
          YfQuietButton(
            label: w('Draw an area to avoid'),
            icon: Ph.scribble,
            onPage: true,
            onTap: () {
              setState(() => _drawing = true);
              _sheet.go(SheetRest.low);
            },
          ),
        if (areas.isNotEmpty)
          YfCard.rows([
            for (final (i, a) in areas.indexed)
              YfRow(
                icon: Ph.prohibit,
                title: w('Area {n}', {'n': i + 1}),
                detail: ref.watch(amountsProvider).area(yfArea(ring: a)),
                trailing: YfIconButton(
                  icon: Ph.trash,
                  label: w('Take area {n} away', {'n': i + 1}),
                  onTap: () => _put([...areas]..removeAt(i)),
                ),
              ),
          ]),
        if (ref.watch(entriesProvider).any((e) => e.route == '/garage'))
          YfCard(
            child: YfRow(
              icon: Ph.garage,
              title: w('Your vehicles'),
              detail: w('Low bridges and weak roads are left out for a large one, where they are known.'),
              onTap: () => context.push('/garage'),
            ),
          ),
      ],
    );
  }
}
