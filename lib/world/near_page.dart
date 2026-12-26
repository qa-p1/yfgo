import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';
import 'around.dart';

/// One choice of a [NearPage]: a word and the kinds behind it.
class NearSort {
  const NearSort(this.title, this.kinds, {this.flags = const [], this.within = 5000, this.keep});

  /// English, shown through `w()`.
  final String title;
  final List<String> kinds, flags;
  final double within;
  final bool Function(Spot s)? keep;
}

/// What of a few kinds is around you, on the map and as a list, the nearest first. Many small pages are this one: water, shade,
/// places to pray, huts.
class NearPage extends ConsumerStatefulWidget {
  const NearPage({
    super.key,
    required this.title,
    required this.sorts,
    this.said,
    this.none,
    this.above = const [],
    this.below = const [],
    this.first = 0,
    this.at,
  });
  final String title;
  final List<NearSort> sorts;

  /// Under the title.
  final Widget? said;

  /// What it says when nothing is known here.
  final String? none;

  /// Above and below the list.
  final List<Widget> above, below;
  final int first;
  final Point? at;
  @override
  ConsumerState<NearPage> createState() => _NearPageState();
}

class _NearPageState extends ConsumerState<NearPage> with OnMap {
  late int _sort = widget.first.clamp(0, widget.sorts.length - 1);
  late final Point _at = widget.at ?? ref.read(meProvider).at ?? hands.middle;
  final Map<int, List<(Spot, double)>> _found = {};
  AppFailure? _failure;
  int _shown = 30;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  Future<void> _ask() async {
    final i = _sort, s = widget.sorts[i];
    if (_found.containsKey(i)) return;
    setState(() => _failure = null);
    try {
      await for (final l in placesComing(ref, _at, kinds: s.kinds, flags: s.flags, within: s.within, most: 120)) {
        if (!mounted) return;
        final first = _found[i]?.isEmpty ?? true;
        setState(
          () => _found[i] = [
            for (final n in l)
              if (realNature(n.place))
                if (Spot.of(n.place) case final Spot x when s.keep?.call(x) ?? true) (x, n.metres),
          ],
        );
        redraw();
        // What comes later does not move the map again.
        final near = _found[i]!.take(12).map((x) => x.$1.at).toList();
        if (near.isNotEmpty && first) aim(() => hands.fit([_at, ...near], most: 16).ignore());
      }
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped && i == _sort) setState(() => _failure = e);
    }
  }

  @override
  void drawOnMap() => showSpots(hands, [for (final (s, _) in _found[_sort] ?? const <(Spot, double)>[]) s]);

  @override
  Widget build(BuildContext context) {
    final l = _found[_sort], p = context.yf;
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          PageTop(widget.title),
          ?widget.said,
          if (widget.sorts.length > 1)
            YfChips<int>(
              scroll: true,
              value: _sort,
              choices: [for (final (i, s) in widget.sorts.indexed) YfChoice(i, w(s.title))],
              onChanged: (x) {
                setState(() {
                  _sort = x;
                  _shown = 30;
                });
                redraw();
                _ask();
              },
            ),
        ],
      ),
      children: [
        ...widget.above,
        if (_failure != null)
          CalmCard(_failure!.say, icon: Ph.cloudSlash, action: w('Try again'), onAction: _ask)
        else if (l == null)
          const RowsComing(rows: 5)
        else if (l.isEmpty)
          CalmCard(
            widget.none ?? w('Nothing like it is known around here.'),
            icon: Ph.mapPin,
            detail: w('If you know one, add it to the map for everybody.'),
          )
        else
          RowsCard([
            for (final (s, m) in l.take(_shown))
              PlaceRow(
                s,
                metres: m,
                when: Clock.unix,
                onTap: () => context.push('/place', extra: s),
              ),
          ]),
        if ((l?.length ?? 0) > _shown)
          YfQuietButton(label: w('Show more'), onPage: true, onTap: () => setState(() => _shown += 40)),
        ...widget.below,
        Text(
          w('From the open map. What nobody has mapped is missing.'),
          style: YfType.caption.copyWith(color: p.inkSoft),
        ),
      ],
    );
  }
}
