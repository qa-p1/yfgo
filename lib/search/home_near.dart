import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/location.dart';
import '../core/log.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/covered.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/hands.dart';
import '../map/ui/place_row.dart';
import '../map/yf_map.dart';
import '../place/place.dart';
import '../world/area_online.dart';
import '../world/regions.dart';
import 'around_page.dart';

/// What the start page has when it is pulled up: where the person was last, and what is good now around the part of the map
/// that is seen. Nothing is looked for before somebody pulls it up.
class HomeNear extends ConsumerStatefulWidget {
  const HomeNear({super.key});
  @override
  ConsumerState<HomeNear> createState() => _HomeNearState();
}

class _HomeNearState extends ConsumerState<HomeNear> {
  List<AroundPart>? _parts;
  Point? _for;
  int _when = 0;
  bool _busy = false;
  Timer? _soon;
  late final MapHands _map = ref.read(mapProvider);

  @override
  void initState() {
    super.initState();
    Covered.rest.addListener(_look);
    _map.resting.addListener(_moved);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    Covered.rest.removeListener(_look);
    _map.resting.removeListener(_moved);
    _soon?.cancel();
    super.dispose();
  }

  /// The map shows another part of the world now. In a wide window the list is always beside it. Who only passes by loads nothing.
  void _moved() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 900), _look);
  }

  Future<void> _look() async {
    if (_busy || !mounted || ModalRoute.isCurrentOf(context) == false) return;
    final size = MediaQuery.sizeOf(context);
    // Low on a phone: nobody sees it.
    if (!MapPage.atSide(size) && Covered.rest.value.bottom < size.height * 0.42) return;
    final at = _map.middle;
    if (_for != null && metresBetween(at, _for!) < 700 && Clock.unix - _when < 900) return;
    // From far "around here" is a country.
    if (_parts != null && (_map.cam.value?.zoom ?? 15) < 11) return;
    _busy = true;
    try {
      final index =
          await ref.read(areaOnlineProvider).index(at, whole: false) ?? (await ref.read(engineProvider.future)).index;
      if (!mounted) return;
      final l = index == null
          ? const <AroundPart>[]
          : await aroundParts(index, at, Clock.unix, amounts: ref.read(amountsProvider));
      if (!mounted) return;
      setState(() {
        _parts = l.take(3).toList();
        _for = at;
        _when = Clock.unix;
      });
    } on Object catch (e) {
      Log.warn('home', e);
      if (mounted) setState(() => _parts ??= const []);
    } finally {
      _busy = false;
      if (mounted && metresBetween(at, _map.middle) > 700) _moved(); // it went on meanwhile
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider.select((m) => m.at)), parts = _parts;
    final last = ref.watch(recentsProvider).where((r) => r.spot != null).take(3).toList();
    void open(Spot s) => Place.open(context, s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (last.isNotEmpty) ...[
          YfSection(w('Last')),
          RowsCard([
            for (final r in last)
              PlaceRow(
                r.spot!,
                title: ref.watch(yourPlaceProvider(r.spot!))?.title,
                metres: metresFrom(me, r.spot!.at),
                onTap: () => open(r.spot!),
              ),
          ]),
        ],
        if (parts == null)
          const RowsComing(rows: 4)
        else
          for (final p in parts) ...[
            YfSection(p.title),
            RowsCard([
              for (final n in p.places)
                PlaceRow(
                  Spot.of(n.place),
                  // As in the rows above: from where the person is. For who looks at another city it says nothing.
                  metres: me == null
                      ? n.metres
                      : metresBetween(me, _for ?? me) > 100000
                      ? null
                      : metresFrom(me, Spot.of(n.place).at),
                  said: p.why[n.place.id],
                  onTap: () {
                    ref.read(recents).add(spot: Spot.of(n.place));
                    open(Spot.of(n.place));
                  },
                ),
            ]),
          ],
      ],
    );
  }
}
