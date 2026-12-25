import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/search.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/rust.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/steps.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/geo.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import '../world/ways.dart';
import 'rounds.dart';

/// "I have 40 minutes": a round that starts and ends here, another one with each tap.
class RoundPage extends ConsumerStatefulWidget {
  const RoundPage({super.key, this.surprise = false, this.shade = false, this.by = YfBy.walk});

  /// Through streets where the person has never been.
  final bool surprise;

  /// Where the houses give shade.
  final bool shade;
  final YfBy by;
  @override
  ConsumerState<RoundPage> createState() => _RoundPageState();
}

class _RoundPageState extends ConsumerState<RoundPage> with OnMap {
  final _latest = Latest();
  Timer? _wait;
  double _minutes = 40;
  late YfBy _by = widget.by;
  late YfWish _wish = widget.surprise
      ? YfWish.newStreets
      : widget.shade
      ? YfWish.shade
      : YfWish.quiet;
  late int _seed = DateTime.now().millisecondsSinceEpoch % 100000;
  Way? _way;
  List<(YfPlace, double)> _see = const [];
  AppFailure? _failure;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _latest.stop();
    super.dispose();
  }

  Point? get _me => ref.read(meProvider).at;

  Future<void> _find() async {
    final me = _me;
    if (me == null) return setState(() => _busy = false);
    setState(() => _busy = true);
    try {
      final way = await _latest((stop) => ref.read(roundsProvider).make(me, _minutes * 60, _by, _wish, _seed, stop));
      if (!mounted) return;
      setState(() {
        _way = way;
        _see = const [];
        _failure = null;
        _busy = false;
      });
      redraw();
      final index = await ref.read(areaOnlineProvider).best(way.line.first);
      final l = index == null ? const <(YfPlace, double)>[] : await passed(index, way);
      if (!mounted || _way != way) return;
      setState(() => _see = l);
      redraw();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (!mounted || e.stopped) return;
      setState(() {
        _failure = e;
        _way = null;
        _see = const [];
        _busy = false;
      });
      redraw();
    }
  }

  void _soon() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 180), _find);
  }

  @override
  List<String> get overlays => const ['route', 'dots', 'pins', 'lines'];

  @override
  void drawOnMap() {
    final way = _way;
    if (way == null) return hands.wipe(overlays);
    hands.put('route', collection([lineOf(way.line)]));
    showSpots(hands, [for (final (p, _) in _see) Spot.of(p)], pins: 6);
    hands.fit(way.line);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(meProvider.select((m) => m.at != null), (_, here) => here ? _find() : null);
    final p = context.yf, m = ref.watch(amountsProvider), foot = ref.watch(onFootProvider), way = _way;
    final here = ref.watch(meProvider.select((m) => m.at != null));
    return MapPage(
      head: PageTop(widget.surprise ? w('Surprise me') : w('Round trip')),
      bottom: Row(
        spacing: 8,
        children: [
          Expanded(
            child: YfPrimaryButton(
              label: w('Start'),
              icon: PhFill.navigationArrow,
              onTap: way == null || _busy
                  ? null
                  : () => context.push(
                      '/guide',
                      extra: Going(
                        way: way,
                        to: Spot(at: way.line.last, name: w('Back where you started'), source: 'you'),
                        home: true,
                      ),
                    ),
            ),
          ),
          Expanded(
            child: YfQuietButton(
              label: w('Another'),
              icon: Ph.shuffle,
              onPage: true,
              onTap: here
                  ? () {
                      _seed++;
                      _find();
                    }
                  : null,
            ),
          ),
        ],
      ),
      children: [
        if (!here)
          YfEmpty(
            icon: Ph.gpsSlash,
            title: w('Where do you start?'),
            detail: w('A round needs to know where you are.'),
            action: YfPrimaryButton(
              label: w('Use my location'),
              icon: Ph.crosshair,
              onTap: () => ref.read(meProvider.notifier).ask(),
            ),
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(m.time(_minutes * 60), style: YfType.headline.copyWith(color: p.ink)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _busy
                      ? w('Looking')
                      : way == null
                      ? ''
                      : [
                          _by == YfBy.walk ? foot.way(way.metres) : m.way(way.metres),
                          w('{way} up', {'way': m.height(way.about.climb)}),
                        ].join(', '),
                  textAlign: TextAlign.end,
                  style: YfType.number.copyWith(color: p.inkSoft),
                ),
              ),
            ],
          ),
          Semantics(
            label: w('Minutes'),
            child: Slider(
              value: _minutes,
              min: 10,
              max: 120,
              divisions: 22,
              semanticFormatterCallback: (v) => m.time(v * 60),
              onChanged: (v) {
                setState(() => _minutes = v);
                _soon();
              },
            ),
          ),
          YfChips<YfWish>(
            value: _wish,
            choices: [
              YfChoice(YfWish.quiet, w('Quiet'), icon: Ph.leaf),
              if (_by == YfBy.walk) YfChoice(YfWish.shade, w('Shade'), icon: Ph.sun),
              YfChoice(YfWish.short, w('Any street'), icon: Ph.shuffle),
              YfChoice(YfWish.newStreets, w('New streets'), icon: Ph.sparkle),
            ],
            onChanged: (x) {
              _wish = x;
              _find();
            },
          ),
          YfChips<YfBy>(
            value: _by,
            choices: [
              YfChoice(YfBy.walk, w('On foot'), icon: Ph.personSimpleWalk),
              YfChoice(YfBy.bike, w('By bike'), icon: Ph.bicycle),
            ],
            onChanged: (x) {
              _by = x;
              if (x != YfBy.walk && _wish == YfWish.shade) _wish = YfWish.quiet;
              _find();
            },
          ),
          if (_failure case final f?)
            YfCard(
              child: YfRow(icon: Ph.warning, title: f.say, detail: w('Another length or another start may work.')),
            ),
          if (way != null && way.from.isNotEmpty)
            Text(w('Found by {name}', {'name': way.from}), style: YfType.caption.copyWith(color: p.inkSoft)),
          if (_wish == YfWish.newStreets)
            Text(
              w('Prefers streets that are not in your recorded walks and drives.'),
              style: YfType.caption.copyWith(color: p.inkSoft),
            ),
          if (way != null)
            YfCard(
              child: YfRow(
                icon: Ph.mountains,
                title: w('Heights, steps, save or send'),
                onTap: () => Directions.show(context, way.core, title: w('Round trip'), from: way.from),
              ),
            ),
          if (_see.isNotEmpty) ...[
            YfSection(
              w('You pass'),
              trailing: _by == YfBy.walk
                  ? YfIconButton(
                      icon: Ph.headphones,
                      label: w('Tell me their stories on the way'),
                      onTap: () => context.push('/walk/guide', extra: way),
                    )
                  : null,
            ),
            RowsCard([
              for (final (x, at) in _see)
                PlaceRow(
                  Spot.of(x),
                  said: w('After {way}', {'way': m.way(at)}),
                  onTap: () => Place.open(context, Spot.of(x)),
                ),
            ]),
          ],
        ],
      ],
    );
  }
}
