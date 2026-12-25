import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/entries.dart';
import '../core/location.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/ui/chip.dart';
import '../core/words/winds.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../core/parked.dart';
import '../map/chrome.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import '../search/search.dart';
import 'facts.dart';
import 'info.dart';
import 'mine.dart';
import 'place.dart';

/// What a tap on your own dot opens: where you are, and everything that is done with that.
class HerePage extends ConsumerStatefulWidget {
  const HerePage({super.key});
  @override
  ConsumerState<HerePage> createState() => _HerePageState();
}

class _HerePageState extends ConsumerState<HerePage> {
  /// The place whose address is shown. It changes only after a real move, so that a drive does not ask for one each second.
  Spot? _spot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(meProvider).at == null) return;
      final hands = ref.read(mapProvider);
      if (hands.follow.value == Follow.off) hands.follow.value = Follow.centre;
    });
  }

  void _move(Point at) {
    if (_spot == null || metresBetween(_spot!.at, at) > 40) _spot = Spot(at: at, source: 'you');
  }

  Spot get _now {
    final at = ref.read(meProvider).at ?? _spot!.at, a = ref.read(placeProvider(_spot!)).value?.address;
    final street = [a?.street ?? '', a?.house ?? ''].where((x) => x.isNotEmpty).join(' ');
    return Spot(at: at, name: street, source: 'you');
  }

  Future<void> _role(String role, String said) async {
    final yours = ref.read(yourPlaces), s = _now;
    final before = ref.read(yourPlacesProvider).where((y) => y.role == role).firstOrNull;
    await yours.role(s, role);
    if (!mounted) return;
    showYfToast(
      context,
      said,
      action: w('Undo'),
      onAction: () => before == null ? yours.set(s, {'role': null}) : yours.role(before.spot, role),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf, a = ref.watch(amountsProvider), me = ref.watch(meProvider), here = me.here;
    if (here == null) {
      return MapPage(
        head: PageTop(w('Where you are')),
        children: [
          Text(sayNoHere(me.no), style: YfType.body.copyWith(color: p.inkSoft)),
          YfPrimaryButton(
            label: w('Look again'),
            onTap: () async {
              final no = await ref.read(meProvider.notifier).ask();
              if (context.mounted && no != NoHere.none) showNoHere(context, ref, no);
            },
          ),
        ],
      );
    }
    _move(here.at);
    final info = ref.watch(placeProvider(_spot!)).value, address = info?.address;
    final street = [address?.street ?? '', address?.house ?? ''].where((x) => x.isNotEmpty).join(' ');
    final area = [address?.area ?? '', address?.city ?? ''].where((x) => x.isNotEmpty).toSet().join(', ');
    final car = ref.watch(parkedProvider);
    final roles = {for (final y in ref.watch(yourPlacesProvider)) y.role: y};
    final spot = _spot!;
    void go(String route, [Object? extra]) => context.push(route, extra: extra);
    Widget row(IconData icon, String title, VoidCallback onTap, {String detail = ''}) =>
        YfRow(icon: icon, title: title, detail: detail.isEmpty ? null : detail, onTap: onTap);

    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('You are here')),
          if (street.isNotEmpty || area.isNotEmpty)
            Text(
              [street, area].where((x) => x.isNotEmpty).join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: YfType.strong.copyWith(color: p.ink),
            ),
          Text(
            [
              if (here.old)
                w('seen last at {t}', {'t': a.hour(here.when.round())})
              else if (here.off > 0)
                w('within {n}', {'n': a.height(math.max(1, here.off))}),
              if (here.height case final h?) w('{n} above the sea', {'n': a.height(h)}),
              if (here.speed > 0.8) '${a.speed(here.speed)} ${a.speedWord}',
              if (me.compass >= 0) w('looking {wind}', {'wind': wind(me.compass)}),
            ].join(', '),
            style: YfType.caption.copyWith(color: p.inkSoft, fontSize: 14),
          ),
        ],
      ),
      children: [
        SizedBox(
          height: YfSize.minTap,
          child: ListView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            children: [
              for (final c in [
                MapChip(icon: Ph.shareNetwork, label: w('Share where I am'), onTap: () => Place.share(context, _now)),
                MapChip(
                  icon: Ph.bookmarkSimple,
                  label: w('Save'),
                  onTap: () async {
                    // The toast stays when this page is left.
                    final s = _now,
                        yours = ref.read(yourPlaces),
                        all = Navigator.of(context, rootNavigator: true).context;
                    await yours.set(s, {'saved': true});
                    if (!context.mounted) return;
                    showYfToast(
                      context,
                      w('Saved.'),
                      action: w('Name it'),
                      onAction: () => all.mounted ? nameIt(all, s) : null,
                    );
                  },
                ),
                MapChip(icon: Ph.compass, label: w('What is around me'), onTap: () => go('/around')),
              ]) ...[c, const SizedBox(width: 8)],
            ],
          ),
        ),
        if (me.compassLost) const _Eight(),
        YfCard.rows([
          if (car == null)
            row(Ph.car, w('I parked here'), () {
              ref.read(parkedProvider.notifier).here(here.at);
              go('/parked');
            }, detail: w('Find it again, with floor, photo and meter'))
          else ...[
            row(Ph.car, w('To your car'), () => go('/parked'), detail: a.way(metresBetween(here.at, car.at))),
            row(Ph.mapPin, w('I parked here now'), () {
              ref.read(parkedProvider.notifier).here(here.at);
              go('/parked');
            }),
          ],
          row(Ph.mapPin, w('This exact point'), () => Place.open(context, Spot(at: here.at))),
          if (hasPage(ref, '/record'))
            row(
              Ph.path,
              w('Record my way from here'),
              () => go('/record'),
              detail: w('Distance, time, height and speed'),
            ),
          if (hasPage(ref, '/fix/add'))
            row(Ph.plus, w('Add a missing place here'), () => go('/fix/add', Spot(at: here.at))),
        ]),
        YfSection(w('Is this one of yours?')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            MapChip(
              icon: roles.containsKey('home') ? PhFill.house : Ph.house,
              label: w('I live here'),
              onTap: () => _role('home', w('This is your home now.')),
            ),
            MapChip(
              icon: roles.containsKey('work') ? PhFill.briefcase : Ph.briefcase,
              label: w('I work here'),
              onTap: () => _role('work', w('This is your work now.')),
            ),
          ],
        ),
        YfSection(w('Close to you')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (kind, icon, label) in [
              ('toilets', Ph.toilet, w('Toilet')),
              ('atm', Ph.money, w('Cash')),
              ('pharmacy', Ph.pill, w('Pharmacy')),
              ('fuel', Ph.gasPump, w('Fuel')),
              ('food', Ph.forkKnife, w('Food')),
            ])
              MapChip(icon: icon, label: label, onTap: () => Search.near(context, kind)),
            if (hasPage(ref, '/sos')) MapChip(icon: Ph.firstAidKit, label: w('Help now'), onTap: () => go('/sos')),
          ],
        ),
        CodesCard(at: spot.at),
      ],
    );
  }
}

/// The compass is not sure: a phone that is moved in an eight finds the north again.
class _Eight extends StatefulWidget {
  const _Eight();
  @override
  State<_Eight> createState() => _EightState();
}

class _EightState extends State<_Eight> with SingleTickerProviderStateMixin {
  late final AnimationController _go = AnimationController(vsync: this, duration: const Duration(seconds: 3));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _go.stop() : _go.repeat();
  }

  @override
  void dispose() {
    _go.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return YfCard(
      child: Row(
        spacing: 14,
        children: [
          SizedBox(
            width: 92,
            height: 56,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _go,
                builder: (context, child) {
                  final t = _go.value * 2 * math.pi;
                  return CustomPaint(
                    painter: _EightLine(p.line),
                    child: Align(
                      alignment: Alignment(math.sin(t) * 0.8, math.sin(2 * t) * 0.7),
                      child: Transform.rotate(angle: math.cos(t) * 0.5, child: child),
                    ),
                  );
                },
                child: Icon(PhFill.deviceMobile, size: 24, color: p.ink),
              ),
            ),
          ),
          Expanded(
            child: Text(
              w('The arrow is not sure where you look. Move the phone in an eight once or twice.'),
              style: YfType.body.copyWith(color: p.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _EightLine extends CustomPainter {
  const _EightLine(this.colour);
  final Color colour;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i <= 60; i++) {
      final t = i / 60 * 2 * math.pi;
      final x = size.width / 2 + math.sin(t) * (size.width / 2 - 12) * 0.8;
      final y = size.height / 2 + math.sin(2 * t) * (size.height / 2 - 12) * 0.7;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = colour,
    );
  }

  @override
  bool shouldRepaint(_EightLine old) => old.colour != colour;
}
