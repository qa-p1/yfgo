import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import '../world/bikes.dart';

/// Shared bikes: how many are free and how many docks, now.
class BikesPage extends ConsumerStatefulWidget {
  const BikesPage({super.key, this.around});
  final Spot? around;
  @override
  ConsumerState<BikesPage> createState() => _BikesPageState();
}

class _BikesPageState extends ConsumerState<BikesPage> with OnMap {
  List<SharedBike>? _all;
  AppFailure? _failure;
  bool _bring = false;
  Timer? _again;
  late final Point _at = widget.around?.at ?? ref.read(meProvider).at ?? hands.middle;

  @override
  void initState() {
    super.initState();
    _ask();
    _again = Timer.periodic(const Duration(seconds: 75), (_) => onTop ? _ask() : null);
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _ask() async {
    try {
      final l = await ref.read(sharedBikesProvider).near(_at);
      if (!mounted) return;
      final first = _all == null;
      setState(() {
        _all = l;
        _failure = null;
      });
      if (onTop) _draw(fit: first);
    } on AppFailure catch (e) {
      if (mounted) setState(() => _failure = e);
    }
  }

  int? _count(SharedBike b) => _bring ? b.docks : b.bikes;
  bool _good(SharedBike b) => (_bring ? b.takes : b.rents) && _count(b) != 0;
  List<SharedBike> get _shown => [
    for (final b in _all ?? const <SharedBike>[])
      if (!_bring || !b.single) b,
  ];

  @override
  void drawOnMap() => _draw(fit: true);

  void _draw({required bool fit}) {
    final l = _shown.take(40).toList();
    hands.mark([
      if (widget.around != null) Pin(_at, icon: 'flag', id: 'to', order: 99),
      for (final (i, b) in l.indexed)
        Pin(
          b.at,
          icon: _count(b) == null || b.single ? 'bicycle_rental' : '${_count(b)!.clamp(0, 20)}',
          id: 'b$i',
          size: _good(b) ? 0.8 : 0.6,
          order: 60 - i,
          spot: _spot(b),
        ),
    ]);
    if (fit && l.isNotEmpty) hands.fit([_at, for (final b in l.take(8)) b.at]);
  }

  Spot _spot(SharedBike b) => Spot(
    at: b.at,
    name: b.name.isEmpty ? (b.scooter ? w('A free scooter') : w('A free bike')) : b.name,
    kind: 'bicycle_rental',
    source: b.by,
  );

  String _say(SharedBike b) {
    final m = ref.read(amountsProvider), old = b.when == 0 ? 0 : (Clock.unix - b.when) ~/ 60;
    return [
      if (!b.single) ...[
        if (!b.rents && !b.takes)
          w('closed now')
        else ...[
          if (b.bikes case final n?) wn(n, '{n} bike', '{n} bikes'),
          if (b.docks case final n?) wn(n, '{n} free dock', '{n} free docks'),
        ],
      ],
      m.way(metresBetween(_at, b.at)),
      if (old >= 3) w('{n} min old', {'n': old}),
      b.by,
    ].where((x) => x.isNotEmpty).join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, l = _shown, f = _failure;
    return MapPage(
      head: PageTop(
        w('Shared bikes'),
        actions: [YfIconButton(icon: Ph.arrowClockwise, label: w('Ask again'), onTap: _ask)],
      ),
      children: [
        YfSegmented<bool>(
          values: const [false, true],
          labels: [w('Take one'), w('Bring it back')],
          value: _bring,
          onChanged: (x) {
            setState(() => _bring = x);
            redraw();
          },
        ),
        if (f != null && _all == null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  f is OnlyOffline
                      ? w('How many bikes are free is only known online, and "Only offline" is on.')
                      : f.say,
                  style: YfType.strong.copyWith(color: p.ink),
                ),
                YfQuietButton(label: w('Try again'), icon: Ph.arrowClockwise, onTap: _ask),
              ],
            ),
          )
        else if (_all == null)
          const RowsComing(rows: 4)
        else if (l.isEmpty)
          YfEmpty(
            icon: Ph.bicycle,
            title: w('No shared bikes are told here'),
            detail: w('Within 1.5 km no system says openly where its bikes are.'),
          )
        else
          YfCard.rows([
            for (final b in l.take(30))
              YfRow(
                icon: b.single ? Ph.bicycle : Ph.mapPin,
                title: _spot(b).title,
                detail: _say(b),
                trailing: b.link.isEmpty
                    ? null
                    : YfIconButton(
                        icon: Ph.arrowSquareOut,
                        label: w('Open {name}', {'name': b.by}),
                        onTap: () => launchUrl(Uri.parse(b.link), mode: LaunchMode.externalApplication).ignore(),
                      ),
                onTap: () => Directions.open(context, _spot(b), by: YfBy.walk),
              ),
          ]),
        if (l.isNotEmpty)
          Text(w('From the open lists of the systems.'), style: YfType.caption.copyWith(color: p.inkSoft)),
      ],
    );
  }
}
