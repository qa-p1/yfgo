import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/leave.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../map/style.dart' show hex;
import '../world/ride_view.dart';
import '../world/rides.dart';
import 'riding.dart';
import 'ticket_card.dart';

/// A ride that runs: where to get off, how many stops are left, and the wake.
class RidePage extends ConsumerStatefulWidget {
  const RidePage({super.key, this.ride, this.to});

  /// Null shows the one that runs already.
  final Ride? ride;
  final Spot? to;
  @override
  ConsumerState<RidePage> createState() => _RidePageState();
}

class _RidePageState extends ConsumerState<RidePage> with OnMap {
  @override
  void initState() {
    super.initState();
    if (widget.ride case final r?) {
      Future.microtask(() => ref.read(ridingProvider.notifier).start(r, widget.to!));
    }
  }

  @override
  List<String> get overlays => const ['route', 'dots', 'pins'];

  @override
  void drawOnMap() {
    final v = ref.read(ridingProvider), p = context.yf, r = v?.ride ?? widget.ride;
    final to = v?.to ?? widget.to;
    if (r == null) {
      if (to != null) hands.mark([Pin(to.at, icon: 'flag', id: 'to')]);
      return;
    }
    hands
      ..put(
        'route',
        collection([
          for (final x in r.parts)
            if (x.line.length > 1)
              x.vehicle == null ? lineOf(x.line, {'dash': 1}) : lineOf(x.line, {'c': hex(lineColour(x.vehicle!, p))}),
        ]),
      )
      ..put(
        'dots',
        collection([
          for (final x in r.rides)
            for (final s in x.stops) pointAt(s.at, {'c': hex(lineColour(x.vehicle!, p)), 'r': 5}),
        ]),
      )
      ..mark([if (to != null) Pin(to.at, icon: 'flag', id: 'to', order: 99, text: to.title)]);
    _show(v?.part ?? 0);
  }

  void _show(int part) {
    final r = ref.read(ridingProvider)?.ride ?? widget.ride, x = r?.parts.elementAtOrNull(part);
    if (x == null) return;
    final me = ref.read(meProvider).at;
    hands.fit([if (me != null && !x.rides) me, ...x.line]);
  }

  Future<void> _stop() async {
    await ref.read(ridingProvider.notifier).stop();
    if (mounted) leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(ridingProvider), n = ref.read(ridingProvider.notifier), p = context.yf;
    final m = ref.watch(amountsProvider);
    ref.listen(ridingProvider.select((v) => v?.part), (_, x) => x != null && onTop ? _show(x) : null);
    if (v == null) {
      return MapPage(
        head: PageTop(w('Your ride')),
        children: [
          if (widget.ride == null)
            YfEmpty(
              icon: Ph.train,
              title: w('No ride runs'),
              detail: w('Choose metro or bus in directions, and tap "Go, and wake me".'),
            ),
        ],
      );
    }
    final car = v.now, next = v.vehicle, on = car != null && car.rides, wake = ref.watch(setting(wakeSetting));
    final stop = on ? car.stops.last.name : (next?.stops.last.name ?? v.to.title);
    final minutes = (v.seconds / 60).round();
    return MapPage(
      head: PageTop(
        w('To {place}', {'place': v.to.title}),
        actions: [YfIconButton(icon: Ph.x, label: w('End this ride'), onTap: _stop)],
      ),
      bottom: v.ringing.isNotEmpty
          ? YfPrimaryButton(label: w('I am awake'), icon: Ph.sun, onTap: n.awake)
          : v.arrived
          ? YfPrimaryButton(label: w('Done'), icon: Ph.check, onTap: _stop)
          : v.ride != null && next != null && !v.aboard
          ? YfPrimaryButton(
              label: w('I am on it'),
              icon: classIcon(next.vehicle!),
              trailing: lineName(next.vehicle!),
              onTap: n.board,
            )
          : on
          ? YfPrimaryButton(label: w('I got off'), icon: Ph.personSimpleWalk, onTap: n.off)
          : null,
      children: [
        if (v.ringing.isNotEmpty)
          Semantics(
            liveRegion: true,
            child: YfCard(
              color: p.accent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(w('Get off soon'), style: YfType.strong.copyWith(color: p.onAccent)),
                  Text(v.ringing, style: YfType.headline.copyWith(color: p.onAccent)),
                ],
              ),
            ),
          )
        else if (v.arrived)
          Text(w('You are there'), style: YfType.headline.copyWith(color: p.ink))
        else if (v.ride == null) ...[
          Text(
            v.metres == null ? w('Waiting for your place') : m.way(v.metres!),
            style: YfType.headline.copyWith(color: p.ink),
          ),
          Text(
            w('I wake you when it is near. There is no timetable here, so in a tunnel I cannot count.'),
            style: YfType.body.copyWith(color: p.inkSoft),
          ),
        ] else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                on
                    ? w('Get off at {stop}', {'stop': stop})
                    : next == null
                    ? w('Walk to {place}', {'place': v.to.title})
                    : w('Go to {stop}', {'stop': next.stops.first.name}),
                style: YfType.headline.copyWith(color: p.ink),
              ),
              Text(
                [
                  if (on) wn(v.stopsLeft, '{n} stop', '{n} stops'),
                  if (on && v.next.isNotEmpty && v.stopsLeft > 1) w('next is {stop}', {'stop': v.next}),
                  if (!on && next != null) ...[
                    lineName(next.vehicle!),
                    if (next.sign.isNotEmpty) w('direction {sign}', {'sign': next.sign}),
                    if (v.ride?.guessed ?? false)
                      w('every few minutes')
                    else if (next.about > 0)
                      w('about every {n} min', {'n': next.about})
                    else
                      minutes > 0 ? w('leaves in {n} min', {'n': minutes}) : w('leaves now'),
                  ] else
                    minutes > 0 ? w('in {n} min', {'n': minutes}) : w('now'),
                  if (on && v.behind >= 60) w('{n} min late', {'n': (v.behind / 60).round()}),
                ].join(', '),
                style: YfType.body.copyWith(color: p.inkSoft),
              ),
            ],
          ),
        if (v.gate || (!on && next != null))
          TicketNow(station: next?.stops.first.name ?? '', at: next?.stops.first.at, large: v.gate),
        YfCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              YfSwitchRow(
                icon: Ph.bell,
                title: w('Wake me before I get off'),
                detail: w('A sound, a knock and a notice. Also with the screen off, and in tunnels by the time.'),
                value: wake,
                onChanged: (x) => ref.read(settingsProvider.notifier).put(wakeSetting, x),
              ),
              if (wake)
                YfChips<int>(
                  inCard: true,
                  value: ref.watch(setting(wakeBefore)),
                  choices: [
                    for (final x in const [60, 120, 240]) YfChoice(x, w('{n} min before', {'n': x ~/ 60})),
                  ],
                  onChanged: (x) => ref.read(settingsProvider.notifier).put(wakeBefore, x),
                ),
            ],
          ),
        ),
        if (on && car.stops.length > 2) _Stops(part: car, left: v.stopsLeft, behind: v.behind),
        if (v.ride case final r?)
          YfCard(
            child: RideSteps(r, to: v.to.title, onSee: (x) => hands.fit(x.line)),
          ),
        if (v.ride?.rides.any((x) => x.about > 0) ?? false)
          Text(
            w('There are no exact minutes for this line. Tap "I am on it" when you get in, then I count from there.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}

/// The stops of the vehicle, the passed ones pale.
class _Stops extends ConsumerWidget {
  const _Stops({required this.part, required this.left, required this.behind});
  final RidePart part;
  final int left;
  final double behind;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), c = lineColour(part.vehicle!, p);
    final all = part.stops, passed = all.length - 1 - left;
    return YfCard(
      child: Column(
        children: [
          for (final (i, s) in all.indexed)
            Opacity(
              opacity: i < passed ? 0.45 : 1,
              child: Row(
                spacing: 14,
                children: [
                  SizedBox(
                    width: 16,
                    height: 34,
                    child: CustomPaint(
                      painter: _Pearl(c, p.surface, first: i == 0, last: i == all.length - 1, here: i == passed),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      s.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (i == all.length - 1 || i == passed ? YfType.strong : YfType.body).copyWith(color: p.ink),
                    ),
                  ),
                  Text(
                    m.hour((s.go > 0 ? s.go : s.come) + behind.round()),
                    style: YfType.numberSmall.copyWith(color: p.inkSoft),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Pearl extends CustomPainter {
  const _Pearl(this.colour, this.back, {required this.first, required this.last, required this.here});
  final Color colour, back;
  final bool first, last, here;
  @override
  void paint(Canvas canvas, Size size) {
    final m = size.center(Offset.zero),
        line = Paint()
          ..color = colour
          ..strokeWidth = 4;
    if (!first) canvas.drawLine(Offset(m.dx, 0), m, line);
    if (!last) canvas.drawLine(m, Offset(m.dx, size.height), line);
    canvas
      ..drawCircle(m, here ? 8 : 6, Paint()..color = colour)
      ..drawCircle(m, here ? 4 : 3, Paint()..color = back);
  }

  @override
  bool shouldRepaint(_Pearl old) => old.colour != colour || old.here != here;
}

/// On the start page while a ride runs.
class RideRuns extends ConsumerWidget {
  const RideRuns({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(ridingProvider);
    if (v == null || v.arrived) return const SizedBox.shrink();
    final on = v.now?.rides ?? false;
    return YfCard(
      child: YfRow(
        icon: Ph.train,
        title: on ? w('Get off at {stop}', {'stop': v.now!.stops.last.name}) : w('To {place}', {'place': v.to.title}),
        detail: on
            ? wn(v.stopsLeft, '{n} stop', '{n} stops')
            : (v.metres == null ? null : ref.watch(amountsProvider).way(v.metres!)),
        onTap: () => context.push('/ride'),
      ),
    );
  }
}
