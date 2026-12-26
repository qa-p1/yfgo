import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../directions/directions.dart';
import '../map/hands.dart';
import '../map/kinds.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/around.dart';

/// Kinds that are worth a way of their own, and how much. A bank is not among them.
const _worth = {
  'sight': 3.0,
  'fort': 3.0,
  'monument': 2.0,
  'ruins': 2.5,
  'viewpoint': 3.0,
  'museum': 2.4,
  'gallery': 1.8,
  'zoo': 1.6, //
  'park': 1.6,
  'garden': 1.8,
  'nature_reserve': 2.2,
  'beach': 2.6,
  'waterfall': 3.0,
  'lake': 1.8,
  'peak': 2.0,
  'market': 1.6,
  'temple': 1.2,
  'gurdwara': 1.4,
  'church': 1.1,
  'mosque': 1.1,
  'theatre': 1.2,
  'cafe': 0.8,
  'tea': 0.8,
  'ice_cream': 0.9,
  'books': 0.9,
};

/// Lists of shops call travel agencies sights. What is worth a way is believed when the map or the encyclopedia knows it; a cafe
/// is only a cafe.
bool _sure(YfPlace p) =>
    p.source != 'overture' || p.wikidata.isNotEmpty || const {'cafe', 'tea', 'ice_cream', 'books'}.contains(p.kind);

/// One good place within your time that you have not seen. Shake the phone, or tap, for another one.
class AnywherePage extends ConsumerStatefulWidget {
  const AnywherePage({super.key});
  @override
  ConsumerState<AnywherePage> createState() => _AnywherePageState();
}

class _AnywherePageState extends ConsumerState<AnywherePage> with OnMap {
  final _dice = math.Random();
  final _shown = <int>{};
  StreamSubscription<UserAccelerometerEvent>? _shake;
  DateTime _last = DateTime(2000);
  int _minutes = 60;
  String _by = 'walk';
  Spot? _spot;
  bool _busy = true;
  AppFailure? _failure;

  @override
  void initState() {
    super.initState();
    // Only a phone has something to shake.
    if (Platform.isAndroid || Platform.isIOS) _listen();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _pick() : null);
  }

  void _listen() => _shake = userAccelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
    if (e.x * e.x + e.y * e.y + e.z * e.z < 220 || !mounted || !onTop) return;
    if (DateTime.now().difference(_last).inSeconds < 2) return;
    _last = DateTime.now();
    HapticFeedback.mediumImpact();
    _pick();
  }, onError: (Object e) => Log.say('shake', '${e.runtimeType}'));

  @override
  void dispose() {
    _shake?.cancel();
    super.dispose();
  }

  Point get _from => ref.read(meProvider).at ?? hands.middle;

  /// Metres that one gets in half of the time, there and back, with some left to look around. Roads are longer than a line.
  double get _far => _minutes * 60 * 0.36 * const {'walk': 1.25, 'bike': 4.2, 'car': 7.5}[_by]! / 1.3;

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final from = _from;
      final l = await placesAt(ref, from, kinds: _worth.keys.toList(), within: _far, most: 1200, whole: false);
      if (!mounted) return;
      final been = [
        for (final y in ref.read(yourPlacesProvider))
          if (y.been) y.spot,
        for (final r in ref.read(recentsProvider)) ?r.spot,
      ];
      final good = [
        for (final n in l)
          if (n.metres > _far * 0.12 && n.place.name.isNotEmpty && _sure(n.place) && !_shown.contains(n.place.id))
            if (Spot.of(n.place) case final s when !been.any(s.same))
              // Known places are more often worth it, the unknown ones have a chance.
              (s, (_worth[n.place.kind] ?? 1) * (0.25 + n.place.known)),
      ];
      if (good.isEmpty) {
        setState(() {
          _busy = false;
          _spot = null;
        });
        return redraw();
      }
      var at = _dice.nextDouble() * good.fold(0.0, (n, x) => n + x.$2);
      final s = good.firstWhere((x) => (at -= x.$2) <= 0, orElse: () => good.last).$1;
      if (s.id != null) _shown.add(s.id!);
      setState(() {
        _spot = s;
        _busy = false;
      });
      redraw();
      unawaited(hands.fit([from, s.at], most: 16));
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _failure = AppFailure.of(e);
          _busy = false;
        });
      }
    }
  }

  @override
  List<String> get overlays => const ['pins'];
  @override
  void drawOnMap() =>
      hands.mark([if (_spot case final s?) Pin(s.at, icon: s.kind, text: titleOf(s), id: 's0', spot: s)]);

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), s = _spot;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Take me anywhere')),
          Text(
            _busy
                ? w('Looking around …')
                : _shake == null
                ? w('One good place that you have not seen.')
                : w('Shake the phone for another one.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPrimaryButton(
              label: w('Go there'),
              icon: PhFill.navigationArrow,
              onTap: s == null ? null : () => Directions.open(context, s),
            ),
          ),
          Expanded(
            child: YfQuietButton(label: w('Another'), icon: Ph.shuffle, onPage: true, onTap: _busy ? null : _pick),
          ),
        ],
      ),
      children: [
        if (s != null)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: YfCard(
              key: ValueKey(s.id),
              child: YfRow(
                icon: Kinds.of(s.kind).icon,
                title: titleOf(s),
                detail: '${Kinds.of(s.kind).title}, ${a.way(metresBetween(_from, s.at))}',
                onTap: () => context.push('/place', extra: s),
              ),
            ),
          )
        else if (_busy)
          const RowsComing(rows: 1)
        else
          CalmCard(
            _failure?.say ?? w('Nothing new within this time.'),
            icon: Ph.compass,
            detail: _failure == null ? w('Take more time, or go faster.') : null,
          ),
        YfChips<int>(
          value: _minutes,
          choices: [
            for (final m in const [30, 60, 120, 240, 480]) YfChoice(m, a.time(m * 60)),
          ],
          onChanged: (m) {
            _minutes = m;
            _pick();
          },
        ),
        YfChips<String>(
          value: _by,
          choices: [
            YfChoice('walk', w('On foot'), icon: Ph.personSimpleWalk),
            YfChoice('bike', w('By bike'), icon: Ph.bicycle),
            YfChoice('car', w('By car'), icon: Ph.car),
          ],
          onChanged: (x) {
            _by = x;
            _pick();
          },
        ),
        Text(
          w('There, some time to look around, and back. Never a place that you opened before.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
