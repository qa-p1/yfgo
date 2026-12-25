import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/hours.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/hours.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/style.dart';
import '../map/ui/place_row.dart';
import 'inside.dart';

/// "Floor by floor": only there when somebody has drawn the inside of this building.
class InsideCard extends ConsumerWidget {
  const InsideCard({super.key, required this.spot});
  final Spot spot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!lostInside.contains(spot.kind)) return const SizedBox.shrink();
    final i = ref.watch(insideProvider(spot)).value;
    if (i == null || i.rooms.length < 3) return const SizedBox.shrink();
    final shops = i.rooms.where((r) => r.of.isNotEmpty && r.name.isNotEmpty).length;
    return RowsCard([
      PlainRow(
        lead: const YfBadge(Ph.stack),
        title: PlainRow.titleText(context, w('Floor by floor')),
        under: PlainRow.underText(
          context,
          [
            wn(i.floors.length, 'One floor', '{n} floors'),
            if (shops > 0) wn(shops, 'one place inside', '{n} places inside'),
          ].join(', '),
        ),
        onTap: () => context.push('/inside', extra: spot),
      ),
    ]);
  }
}

/// The inside of a mall, a station or an airport, one floor at a time.
class InsidePage extends ConsumerStatefulWidget {
  const InsidePage({super.key, required this.spot});
  final Spot spot;
  @override
  ConsumerState<InsidePage> createState() => _InsidePageState();
}

class _InsidePageState extends ConsumerState<InsidePage> with OnMap {
  final _find = TextEditingController();
  double? _floor;
  Inside? _i;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      hands.fly(widget.spot.at, zoom: 17.6, pitch: 0);
    });
  }

  @override
  void dispose() {
    _find.dispose();
    final h = hands;
    unawaited(h.removeLayers(const ['inside'], const ['inside-rooms', 'inside-walls', 'inside-names']));
    super.dispose();
  }

  void _layers() {
    final p = context.yf;
    hands.addLayers(
      {
        'inside': {'type': 'geojson', 'data': collection(const [])},
      },
      [
        {
          'id': 'inside-rooms',
          'type': 'fill',
          'source': 'inside',
          'filter': [
            '==',
            ['geometry-type'],
            'Polygon',
          ],
          'paint': {
            'fill-color': ['get', 'c'],
            'fill-opacity': 0.96,
          },
        },
        {
          'id': 'inside-walls',
          'type': 'line',
          'source': 'inside',
          'filter': [
            '==',
            ['geometry-type'],
            'Polygon',
          ],
          'paint': {'line-color': hex(p.inkFaint), 'line-width': 1},
        },
        {
          'id': 'inside-names',
          'type': 'symbol',
          'source': 'inside',
          'filter': ['has', 't'],
          'layout': {
            'text-field': ['get', 't'],
            'text-font': ['Bricolage'],
            'text-size': 12,
            'text-max-width': 7,
            'symbol-sort-key': ['get', 's'],
          },
          'paint': {'text-color': hex(p.ink), 'text-halo-color': hex(p.surface), 'text-halo-width': 1.6},
        },
      ],
    );
  }

  @override
  void drawOnMap() {
    final i = _i, f = _floor;
    if (i == null || f == null) return;
    _layers();
    final p = context.yf;
    hands.put(
      'inside',
      roomShapes(
        i,
        f,
        (r) => hex(switch (r.kind) {
          RoomKind.corridor || RoomKind.hall => p.surface,
          RoomKind.room when r.of.isNotEmpty => p.raised,
          RoomKind.room => p.surface,
          _ => p.line,
        }),
      ),
    );
  }

  void _to(double f) {
    setState(() => _floor = f);
    redraw();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(insideProvider(widget.spot)), i = a.value;
    if (i != null && !identical(i, _i)) {
      _i = i;
      _floor = i.empty ? null : i.first;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? redraw() : null);
    }
    final f = _floor, ask = _find.text.trim().toLowerCase();
    // Looking for a name looks on all floors, and says on which it is.
    final l = i == null || f == null
        ? <Room>[]
        : [
            for (final r in ask.isEmpty ? i.on(f) : i.rooms)
              if (r.name.isNotEmpty && (r.of.isNotEmpty || r.kind == RoomKind.room))
                if (ask.isEmpty ||
                    r.name.toLowerCase().contains(ask) ||
                    Kinds.of(r.of).title.toLowerCase().contains(ask))
                  r,
          ];
    l.sort((a, b) {
      final x = (a.of.isEmpty ? 1 : 0) - (b.of.isEmpty ? 1 : 0);
      return x != 0 ? x : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(widget.spot.title),
          if (i != null && f != null && i.floors.length > 1)
            YfChips<double>(
              scroll: true,
              choices: [for (final x in i.floors.reversed) YfChoice(x, x == f ? floorName(x) : floorShort(x))],
              value: f,
              onChanged: _to,
            ),
        ],
      ),
      children: [
        if (a.isLoading)
          const RowsComing(rows: 4)
        else if (a.hasError)
          CalmCard(
            AppFailure.of(a.error!).say,
            icon: Ph.cloudSlash,
            action: w('Try again'),
            onAction: () => ref.invalidate(insideProvider(widget.spot)),
          )
        else if (i == null || i.empty)
          CalmCard(
            w('Nobody has drawn this building from inside yet.'),
            icon: Ph.stack,
            detail: w('OpenStreetMap has the floors of many stations, malls and airports, and more come each week.'),
          )
        else ...[
          YfField(
            controller: _find,
            hint: w('A shop, a gate, a lift'),
            icon: Ph.magnifyingGlass,
            onPage: true,
            onChanged: (_) => setState(() {}),
          ),
          if (l.isEmpty)
            CalmCard(ask.isEmpty ? w('Nothing here has a name.') : w('Not found in this building.'), icon: Ph.stack)
          else
            RowsCard([
              for (final r in l.take(80))
                PlainRow(
                  lead: KindBadge(r.of),
                  title: PlainRow.titleText(context, r.name),
                  under: PlainRow.underText(
                    context,
                    [
                      if (r.of.isNotEmpty) Kinds.of(r.of).title,
                      if (ask.isNotEmpty) r.floors.map(floorName).join(', '),
                      if (r.hours.isNotEmpty) ?_open(r),
                    ].join(', '),
                  ),
                  onTap: () {
                    if (!r.floors.contains(_floor)) _to(r.floors.first);
                    hands.fly(r.at, zoom: 19.2);
                    context.push('/place', extra: r.spot);
                  },
                ),
            ]),
          Text(
            w('Drawn by people for OpenStreetMap. What is missing here may still be in the building.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
        ],
      ],
    );
  }

  String? _open(Room r) => switch (OpenHours.at(r.hours, r.at.$1, r.at.$2, Clock.unix)?.open) {
    YfOpen.yes => w('Open'),
    YfOpen.no => w('Closed'),
    _ => null,
  };
}
