import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/view.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/ui/place_row.dart';

/// Distance, area, direction and angle, by tapping on the map.
class MeasurePage extends ConsumerStatefulWidget {
  const MeasurePage({super.key, this.from});
  final Point? from;
  @override
  ConsumerState<MeasurePage> createState() => _MeasurePageState();
}

class _MeasurePageState extends ConsumerState<MeasurePage> with OnMap {
  late final List<Point> _points = [?widget.from];
  bool _area = false;

  @override
  List<String> get overlays => const ['area', 'lines', 'dots'];

  @override
  bool onMapTap(MapTap tap) {
    HapticFeedback.selectionClick();
    setState(() => _points.add(tap.at));
    redraw();
    return true;
  }

  void _take(VoidCallback change) {
    setState(change);
    redraw();
  }

  @override
  void drawOnMap() {
    final a = ref.read(amountsProvider), l = _points;
    final ring = [...l, if (_area && l.length > 2) l.first];
    if (_area && l.length > 2) {
      hands.shape('area', [ring], filled: 0.16);
    } else {
      hands.wipe(['area']);
    }
    hands
      ..put(
        'lines',
        collection([
          if (ring.length > 1) lineOf(ring, const {'w': 3.5}),
        ]),
      )
      ..put(
        'dots',
        collection([
          for (final (i, p) in l.indexed) pointAt(p, {if (!_area && i > 0) 't': a.way(_to(i)), 'r': 6}),
        ]),
      );
  }

  /// Metres from the first point to this one, over all between them.
  double _to(int i) {
    var m = 0.0;
    for (var k = 1; k <= i; k++) {
      m += metresBetween(_points[k - 1], _points[k]);
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), l = _points, n = l.length;
    final whole = n < 2 ? 0.0 : _to(n - 1);
    final round = n < 3 ? whole : whole + metresBetween(l.last, l.first);
    final area = _area && n > 2 ? yfArea(ring: l) : 0.0;
    final last = n < 2 ? null : bearingTo(l[n - 2], l[n - 1]);
    final angle = n < 3
        ? null
        : ((bearingTo(l[n - 2], l[n - 3]) - bearingTo(l[n - 2], l[n - 1]) + 540) % 360 - 180).abs();
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(
            w('Measure'),
            actions: [
              if (n > 0)
                YfIconButton(
                  icon: Ph.arrowCounterClockwise,
                  label: w('Take the last point away'),
                  onTap: () => _take(_points.removeLast),
                ),
              if (n > 1) YfIconButton(icon: Ph.trash, label: w('Start again'), onTap: () => _take(_points.clear)),
            ],
          ),
          Text(
            n < 2
                ? w('Tap on the map, point after point.')
                : _area
                ? (n < 3 ? w('One more point makes an area.') : a.area(area))
                : a.way(whole),
            style: (n < 2 ? YfType.body : YfType.headline).copyWith(color: n < 2 ? p.inkSoft : p.ink),
          ),
        ],
      ),
      children: [
        YfSegmented<bool>(
          values: const [false, true],
          labels: [w('Distance'), w('Area')],
          value: _area,
          onChanged: (x) => _take(() => _area = x),
        ),
        if (n > 1)
          RowsCard([
            if (_area && n > 2)
              PlainRow(
                lead: const YfBadge(Ph.path),
                title: PlainRow.titleText(context, w('Around it: {way}', {'way': a.way(round)})),
              ),
            PlainRow(
              lead: const YfBadge(Ph.arrowUpRight),
              title: PlainRow.titleText(
                context,
                w('The last piece: {way} to the {wind}', {
                  'way': a.way(metresBetween(l[n - 2], l[n - 1])),
                  'wind': wind(last!),
                }),
              ),
              under: PlainRow.underText(context, '${last.round() % 360}°'),
            ),
            if (angle != null)
              PlainRow(
                lead: const YfBadge(Ph.angle),
                title: PlainRow.titleText(context, w('The corner before it: {n}', {'n': '${angle.round()}°'})),
              ),
            if (!_area && n > 2)
              PlainRow(
                lead: const YfBadge(Ph.lineSegment),
                title: PlainRow.titleText(
                  context,
                  w('Straight from the first to the last: {way}', {'way': a.way(metresBetween(l.first, l.last))}),
                ),
              ),
          ]),
        if (n > 1 && !_area)
          Text(
            w('On foot about {a}, by bike {b}, by car {c}, in a straight line.', {
              'a': a.time(whole / 1.3),
              'b': a.time(whole / 4.5),
              'c': a.time(whole / 11),
            }),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        if (ref.watch(meProvider.select((m) => m.at)) case final me?)
          YfQuietButton(
            label: w('Add where I am'),
            icon: Ph.gpsFix,
            onPage: true,
            onTap: () => _take(() => _points.add(me)),
          ),
      ],
    );
  }
}
