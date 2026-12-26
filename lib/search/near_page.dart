import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/geo.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/regions.dart';
import 'filters_sheet.dart';
import 'finder.dart';
import 'online_near.dart';
import 'search_here.dart';

/// All places of a kind that are near, on the map and as a list: what a chip under the field opens.
class NearPage extends ConsumerStatefulWidget {
  const NearPage({super.key, required this.kind, this.at, this.shape});
  final String kind;

  /// Near this and not near the person: "Cash near here".
  final Spot? at;

  /// Only inside this, as `YfShape.toJson` gives it.
  final String? shape;
  @override
  ConsumerState<NearPage> createState() => _NearPageState();
}

/// Kinds that people look for with one word.
const wideKinds = {
  'restaurant': ['restaurant', 'fast_food'],
  'cafe': ['cafe', 'tea', 'bakery'],
  'atm': ['atm', 'bank'],
  'hospital': ['hospital', 'clinic'],
  'park': ['park', 'garden'],
  'sight': ['sight', 'monument', 'fort', 'ruins', 'viewpoint'],
  'museum': ['museum', 'gallery'],
  'market': ['market', 'mall'],
  'metro': ['metro', 'tram'],
  'worship': ['worship', 'temple', 'mosque', 'church', 'gurdwara', 'synagogue'],
  'hotel': ['hotel', 'hostel', 'guest_house'],
};

class _NearPageState extends ConsumerState<NearPage> with OnMap {
  late final Finder _find;
  final _sheet = MapSheetController()..rest.value = SheetRest.half;
  YfFilter _only = const YfFilter(flags: [], open: false, kinds: []);
  List<YfNear>? _all;
  AppFailure? _failure;
  Point? _from;
  bool _here = false;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _find = Finder(ProviderScope.containerOf(context, listen: false));
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _find.dispose();
    _sheet.dispose();
    super.dispose();
  }

  bool _on((double, double, double, double) v, Point p) =>
      p.$2 >= v.$2 && p.$2 <= v.$4 && (v.$1 <= v.$3 ? p.$1 >= v.$1 && p.$1 <= v.$3 : p.$1 >= v.$1 || p.$1 <= v.$3);

  Future<void> _ask() async {
    final turn = ++_turn;
    final me = ref.read(meProvider).at, seen = hands.seen;
    // The person, while they are on the screen, else the middle of the map.
    final from =
        widget.at?.at ??
        (!_here && me != null && (_on(seen, me) || _from == null && widget.at != null) ? me : hands.middle);
    try {
      final e = await ref.read(engineProvider.future);
      final filter = YfFilter(
        flags: _only.flags,
        open: _only.open,
        kinds: wideKinds[widget.kind] ?? [widget.kind],
        shape: widget.shape,
      );
      List<YfNear>? l = await e.index?.near(
        lon: from.$1,
        lat: from.$2,
        only: filter,
        within: (Kinds.of(widget.kind).reach * 8).clamp(6000, 60000).toDouble(),
        most: 60,
        when: Clock.unix,
      );
      if (turn != _turn || !mounted) return;
      if (e.covers(from)) return _show(l ?? const [], from);
      // What is here already is shown at once, and more comes.
      if (l != null && l.isNotEmpty) _show(l, from);
      await for (final far in nearOnline(ref, from, filter)) {
        if (turn != _turn || !mounted) return;
        if (far != null && far.isNotEmpty) _show(l = far, from);
      }
      if (l == null || l.isEmpty) _show(const [], from);
    } on Object catch (e) {
      if (turn == _turn && mounted) setState(() => _failure = AppFailure.of(e));
    }
  }

  void _show(List<YfNear> l, Point from) {
    final first = _all == null || _all!.isEmpty || _from != from;
    setState(() {
      // A place that two sources have a little differently is shown once.
      final seen = <(String, int, int)>{};
      _all = [
        for (final n in l)
          if (n.place.name.isEmpty ||
              seen.add((n.place.name.toLowerCase(), (n.place.lon * 700).round(), (n.place.lat * 700).round())))
            n,
      ];
      _failure = null;
      _from = from;
    });
    redraw();
    // What comes later does not move the map again.
    if (_all!.isNotEmpty && !_here && first) {
      final near = [from, for (final n in _all!.take(8)) (n.place.lon, n.place.lat)];
      aim(() => hands.fit(near, most: 16).ignore());
    }
  }

  @override
  void drawOnMap() => showSpots(hands, [for (final n in _all ?? const <YfNear>[]) Spot.of(n.place)]);

  @override
  Widget build(BuildContext context) {
    final l = _all, k = Kinds.of(widget.kind), more = _only.flags.length + (_only.open ? 1 : 0);
    void change(YfFilter f) {
      if (!mounted) return; // the filters lie over this page and may outlive it
      setState(() => _only = f);
      _ask();
    }

    return MapPage(
      controller: _sheet,
      onMap: widget.at != null || widget.shape != null
          ? null
          : SearchHere(
              finder: _find,
              onSearch: () {
                _here = true;
                _ask();
              },
            ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(
            widget.at == null || widget.at!.title.isEmpty
                ? k.title
                : w('{kind} near {place}', {'kind': k.title, 'place': widget.at!.title}),
          ),
          Row(
            spacing: 8,
            children: [
              Flexible(
                child: MapChip(
                  icon: Ph.clock,
                  label: w('Open now'),
                  on: _only.open,
                  onTap: () => change(YfFilter(flags: _only.flags, open: !_only.open, kinds: const [])),
                ),
              ),
              Flexible(
                child: MapChip(
                  icon: Ph.slidersHorizontal,
                  label: more == 0 ? w('Filters') : w('Filters, {n}', {'n': more}),
                  on: _only.flags.isNotEmpty,
                  onTap: () => showFilters(
                    context,
                    _only,
                    (flags, open) => change(YfFilter(flags: flags, open: open, kinds: const [])),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      children: [
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.info, action: w('Try again'), onAction: _ask)
        else if (l == null)
          const RowsComing(rows: 5)
        else if (l.isEmpty)
          CalmCard(
            more > 0 ? w('Nothing near you says that in the map.') : w('None of these near you.'),
            icon: k.icon,
            detail: more > 0
                ? w('It is only known where somebody wrote it down.')
                : w('Move the map to look somewhere else.'),
            action: more > 0 ? w('Show all') : null,
            onAction: () => change(const YfFilter(flags: [], open: false, kinds: [])),
          )
        else
          RowsCard([
            for (final n in l)
              PlaceRow(
                Spot.of(n.place),
                metres: n.metres,
                title: ref.watch(yourPlaceProvider(Spot.of(n.place)))?.title,
                onTap: () {
                  ref.read(recents).add(spot: Spot.of(n.place));
                  Place.open(context, Spot.of(n.place));
                },
              ),
          ]),
      ],
    );
  }
}
