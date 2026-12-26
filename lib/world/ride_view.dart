import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/transit.dart';
import '../core/clock.dart';
import '../core/settings.dart';
import '../core/words/words.dart';
import '../map/looks/way_colours.dart';
import 'rides.dart';

/// The colour of a line, as it stands on the trains.
Color lineColour(YfRideVehicle v, YfPalette p) => v.colour == null ? p.accent : solid(v.colour!);
Color onLine(Color c, YfPalette p) =>
    c.computeLuminance() > 0.42 ? (p.isDark ? p.bg : p.ink) : (p.isDark ? p.ink : p.surface);

IconData classIcon(YfRideVehicle v) => switch (v.class_.name) {
  'tram' => Ph.tram,
  'metro' => Ph.subway,
  'train' => Ph.train,
  'bus' => Ph.bus,
  'ferry' => Ph.boat,
  'cable' => Ph.cableCar,
  _ => Ph.train,
};

/// The parts of a ride in a row: 6 min on foot, the Yellow Line, 8 min on foot.
class RideParts extends ConsumerWidget {
  const RideParts(this.ride, {super.key});
  final Ride ride;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf;
    Widget chip(IconData? icon, String text, Color back, Color ink) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(YfRadii.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (icon != null) Icon(icon, size: 15, color: ink),
          if (text.isNotEmpty)
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: YfType.small.weight(640).copyWith(color: ink, fontSize: 13),
              ),
            ),
        ],
      ),
    );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final x in ride.parts)
          if (x.vehicle case final v?)
            () {
              final c = lineColour(v, p);
              return chip(classIcon(v), v.line.isEmpty ? v.long : v.line, c, onLine(c, p));
            }()
          else if (x.arrive - x.leave >= 60)
            chip(
              x.by == YfBy.walk || x.by == YfBy.wheels ? Ph.personSimpleWalk : Ph.bicycle,
              '${((x.arrive - x.leave) / 60).round()}',
              p.raised,
              p.ink,
            ),
      ],
    );
  }
}

/// "Yellow Line", or what else stands on it.
String lineName(YfRideVehicle v) => v.line.isNotEmpty ? v.line : (v.long.isNotEmpty ? v.long : className(v.class_));
String className(YfClass c) => switch (c) {
  YfClass.tram => w('Tram'),
  YfClass.metro => w('Metro'),
  YfClass.train => w('Train'),
  YfClass.bus => w('Bus'),
  YfClass.ferry => w('Ferry'),
  YfClass.cable => w('Cable car'),
  YfClass.other => w('Other'),
};

/// Every part of a ride, from door to door: the walk with the right entrance, the line with its direction, platform and stops.
class RideSteps extends ConsumerWidget {
  const RideSteps(this.ride, {super.key, required this.to, this.onSee});
  final Ride ride;

  /// The name of the target.
  final String to;

  /// Shows a part on the map.
  final ValueChanged<RidePart>? onSee;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider);
    final rows = <Widget>[];
    for (final (i, x) in ride.parts.indexed) {
      final next = ride.parts.skip(i + 1).where((q) => q.rides).firstOrNull;
      final lines = <String>[];
      final String title;
      Color? colour;
      final IconData icon;
      if (x.vehicle case final v?) {
        colour = lineColour(v, p);
        icon = classIcon(v);
        final off = x.stops.isEmpty ? '' : x.stops.last.name;
        title = off.isEmpty ? lineName(v) : w('{line} to {stop}', {'line': lineName(v), 'stop': off});
        final from = x.stops.firstOrNull;
        if (x.sign.isNotEmpty) lines.add(w('Direction {sign}', {'sign': x.sign}));
        if (from != null && from.platform.isNotEmpty) lines.add(w('Platform {n}', {'n': from.platform}));
        if (x.stops.length > 1) lines.add(wn(x.stops.length - 1, '{n} stop', '{n} stops'));
        lines.add(
          ride.guessed
              ? w('about {time}', {'time': m.time((x.arrive - x.leave).toDouble())})
              : x.about > 0
              ? w('comes about every {n} min', {'n': x.about})
              : w('{from} to {to}', {'from': m.hour(x.leave), 'to': m.hour(x.arrive)}),
        );
        if (x.live) lines.add(x.late >= 60 ? w('{n} min late', {'n': (x.late / 60).round()}) : w('on time, live'));
        if (x.last) lines.add(w('the last one today'));
        if (x.cancelled) lines.add(w('cancelled'));
      } else {
        final foot = x.by == YfBy.walk || x.by == YfBy.wheels;
        icon = foot ? Ph.personSimpleWalk : Ph.bicycle;
        final stop = next == null ? to : (next.stops.firstOrNull?.name ?? '');
        final here = i > 0 && next != null && x.metres < 25;
        title = here
            ? w('Change here')
            : (foot ? w('Walk to {place}', {'place': stop}) : w('Cycle to {place}', {'place': stop}));
        if (x.metres >= 25) lines.add(m.way(x.metres));
        if (x.door.isNotEmpty) {
          lines.add(next == null ? w('take exit {n}', {'n': x.door}) : w('entrance {n} is the nearest', {'n': x.door}));
        }
      }
      rows.add(
        YfPress(
          onTap: onSee == null ? null : () => onSee!(x),
          radius: YfRadii.badge,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 24, color: colour ?? p.ink),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(title, style: YfType.strong.copyWith(color: p.ink)),
                      Text(lines.join(', '), style: YfType.caption.copyWith(color: x.cancelled ? p.warn : p.inkSoft)),
                      for (final n in x.news) Text(n, style: YfType.caption.copyWith(color: p.warn)),
                    ],
                  ),
                ),
                Text(m.time((x.arrive - x.leave).toDouble()), style: YfType.numberSmall.copyWith(color: p.inkSoft)),
              ],
            ),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

/// Whether a moment is soon enough to be said in minutes.
String inMinutes(int when) {
  final n = ((when - Clock.unix) / 60).floor();
  return n <= 0 ? w('now') : w('{n} min', {'n': n});
}
