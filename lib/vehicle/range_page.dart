import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Table;
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/db/db.dart' show Table, dbProvider;
import '../core/errors.dart';
import '../core/garage.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/weather.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../world/regions.dart';

/// Degrees at a place now, null when nobody could tell.
Future<double?> heatAt(WidgetRef ref, Point p) async {
  if (ref.read(settingsProvider.notifier).get(onlyOffline)) return null;
  try {
    return (await ref.read(weatherProvider(weatherAt(p)).future).timeout(const Duration(seconds: 3)))
        .at(Clock.unix)
        ?.heat;
  } on Object {
    return null;
  }
}

/// How far today's charge or tank goes: a soft edge on the map, one way or there and back.
class RangePage extends ConsumerStatefulWidget {
  const RangePage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<RangePage> createState() => _RangePageState();
}

class _RangePageState extends ConsumerState<RangePage> with OnMap {
  final _latest = Latest();
  bool _back = false, _busy = false, _begun = false;
  double? _heat;
  List<List<Point>> _edge = const [], _inner = const [];

  /// The saved map ends before the range does.
  bool _cut = false;
  AppFailure? _failure;
  late double _left = _v?.left ?? 1;

  MyVehicle? get _v => ref.read(garageProvider).where((v) => v.id == widget.id).firstOrNull;

  @override
  void initState() {
    super.initState();
    // The garage may still be read from the disk.
    ref.listenManual(garageProvider, (_, _) {
      if (_v == null || _begun) return;
      _begun = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _ask() : null);
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _latest.stop();
    super.dispose();
  }

  Future<void> _ask() async {
    final v = _v, from = ref.read(meProvider).at;
    if (v == null || v.holds <= 0 || from == null) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    _heat ??= await heatAt(ref, from);
    if (!mounted) return;
    final units = v.holds * _left;
    try {
      final roads = (await ref.read(engineProvider.future)).roads;
      if (!mounted) return;
      if (roads == null || ref.read(regionsProvider).isEmpty) {
        throw AppFailure('no-streets', w('Save a map of this region first. The edge is counted on its streets.'));
      }
      final edge = await _latest((stop) async {
        final r = await roads.range(
          from: from,
          vehicle: v.core,
          units: units,
          weather: YfWeather(celsius: _heat ?? 20, wind: 0),
          thereAndBack: _back,
          stop: stop,
        );
        // There and back is counted by the core for each street. The inner edge is where some is still left: so the edge is soft.
        return (await r.edge(limit: units * 0.85, steps: 110), await r.edge(limit: units, steps: 110));
      });
      if (!mounted) return;
      final rings = [for (final l in edge.$2) pointsOf(l)];
      final far = rings.expand((l) => l).fold(0.0, (d, p) => math.max(d, metresBetween(from, p)));
      setState(() {
        _edge = rings;
        _inner = [for (final l in edge.$1) pointsOf(l)];
        _busy = false;
        // Streets are about a third longer than the crow flies. Far less than that means that the saved streets ended.
        _cut = far < units / v.use.$1 * 100000 * (_back ? 0.5 : 1) * 0.35;
      });
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (e.stopped || !mounted) return;
      setState(() {
        _failure = e;
        _busy = false;
      });
    }
  }

  @override
  List<String> get overlays => const ['area'];

  @override
  void drawOnMap() {
    if (_edge.isEmpty) return;
    hands.put(
      'area',
      collection([
        shapeOf(_edge, {'o': 0.12}),
        if (_inner.isNotEmpty) shapeOf(_inner, {'o': 0.14}),
      ]),
    );
    hands.fit([for (final l in _edge) ...l]);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(garageProvider).where((v) => v.id == widget.id).firstOrNull;
    final p = context.yf, m = ref.watch(amountsProvider);
    if (v == null) return MapPage(head: PageTop(w('How far it goes')), children: const []);
    if (v.holds <= 0) {
      return MapPage(
        head: PageTop(w('How far it goes')),
        children: [
          YfEmpty(
            icon: v.electric ? Ph.batteryMedium : Ph.gasPump,
            title: v.electric ? w('How large is the battery?') : w('How large is the tank?'),
            detail: w('With that yfgo can draw how far {name} goes.', {'name': v.title}),
            action: YfPrimaryButton(
              label: w('Write it down'),
              icon: Ph.pencilSimple,
              onTap: () => context.push('/garage/edit', extra: v.id).then((_) => mounted ? _ask() : null),
            ),
          ),
        ],
      );
    }
    final metres = v.holds * _left / v.use.$1 * 100000 * (_back ? 0.5 : 1);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(w('How far it goes')),
          Text(
            _back ? w('About {way}, and home again', {'way': m.way(metres)}) : w('About {way}', {'way': m.way(metres)}),
            style: YfType.heading.copyWith(color: _busy ? p.inkSoft : p.ink),
          ),
        ],
      ),
      children: [
        YfCard(
          child: Column(
            children: [
              YfSliderRow(
                label: v.electric ? w('Charge') : w('Tank'),
                value: _left * 100,
                onChanged: (x) => setState(() => _left = x / 100),
                onChangeEnd: (x) {
                  ref.read(dbProvider).put(Table.vehicles, v.copy(left: x / 100).toJson(), id: v.id, undo: false);
                  _ask();
                },
              ),
              YfSwitchRow(
                icon: Ph.arrowsLeftRight,
                title: w('There and back'),
                value: _back,
                onChanged: (x) {
                  setState(() => _back = x);
                  _ask();
                },
              ),
            ],
          ),
        ),
        if (_failure case final f?)
          YfCard(
            child: Text(f.say, style: YfType.strong.copyWith(color: p.ink)),
          ),
        if (_cut)
          Text(
            w('Your saved map ends before this. The edge on the map is the end of the streets that are saved.'),
            style: YfType.caption.copyWith(color: p.warn),
          ),
        Text(
          _heat == null
              ? w('Counted with hills and a mild day.')
              : w('Counted with hills and {heat} outside.', {'heat': m.heat(_heat!)}),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
