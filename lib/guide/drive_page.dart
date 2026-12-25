import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/bridge/api/stop.dart';
import '../core/entries.dart';
import '../core/errors.dart';
import '../core/leave.dart';
import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/spot.dart';
import '../core/steps.dart';
import '../core/ui/turns.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../map/on_map.dart';
import '../search/search.dart';
import '../world/tales.dart';
import '../world/ways.dart';
import 'guide_map.dart';
import 'guide_service.dart';
import '../core/parked.dart';
import 'parts.dart';
import 'pause.dart';
import 'traffic.dart';
import 'voice.dart';

/// Guidance: the next turn on top, the speed and the limit left, the arrival below. Nothing else, until the sheet is pulled up.
class DrivePage extends ConsumerStatefulWidget {
  const DrivePage({super.key, this.going});

  /// Null: the guidance that runs already.
  final Going? going;
  @override
  ConsumerState<DrivePage> createState() => _DrivePageState();
}

class _DrivePageState extends ConsumerState<DrivePage> with OnMap, GuideMap {
  final _sheet = MapSheetController()..rest.value = SheetRest.low;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final g = widget.going, guide = ref.read(guideProvider.notifier), runs = ref.read(guideProvider) != null;
      if (g != null) {
        await guide.start(g);
      } else if (!runs && !await guide.goOn()) {
        if (mounted) leave(context);
      }
    });
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  Future<void> _stop() async {
    if (ref.read(talesProvider).on) ref.read(talesProvider.notifier).tell(false);
    await ref.read(guideProvider.notifier).stop();
    if (mounted) leave(context);
  }

  Future<void> _addStop(GuideView v) async {
    final guide = ref.read(guideProvider.notifier);
    final gone = v.now?.gone ?? 0;
    final (at, i) = v.way.at(gone);
    final s = await Search.along(
      context,
      AlongAsk(line: [at, ...v.way.line.skip(i)], to: v.going.to.at, by: v.way.about.by, pick: true),
    );
    if (s != null) await guide.goBy(s);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(guideProvider), m = ref.watch(amountsProvider), p = context.yf;
    ref.listen(guideProvider, (_, v) => show(v));
    final foot = ref.watch(onFootProvider), walk = v?.way.travel == Travel.walk;
    final tale = ref.watch(talesProvider.select((t) => t.on ? t.now : null));
    final size = MediaQuery.sizeOf(context), side = MapPage.atSide(size);
    if (v == null) return MapPage(controller: _sheet, head: PageTop(w('Guidance')), children: const []);
    if (v.arrived) return _Arrived(view: v, onDone: _stop);
    // The middle of the map is moved down, so that more of what comes is seen.
    final top = size.height * (side ? 0.34 : 0.42);
    return MapPage(
      controller: _sheet,
      top: top,
      onMap: _OnTheMap(page: this, view: v, top: top),
      head: Row(
        children: [
          _Round(icon: Ph.x, label: w('Stop'), onTap: _stop),
          Expanded(
            child: Semantics(
              label: w('There at {time}, in {left}, {way}', {
                'time': m.hour(v.arrive),
                'left': m.time(v.secondsLeft),
                'way': m.way(v.left),
              }),
              excludeSemantics: true,
              child: Column(
                children: [
                  Text(m.hour(v.arrive), style: YfType.headline.copyWith(color: p.ink)),
                  Text(
                    [
                      walk ? foot.long(v.left, v.secondsLeft) : m.time(v.secondsLeft),
                      m.way(v.left),
                      if (v.jam > 90) w('{time} jam', {'time': m.time(v.jam)}),
                    ].join(', '),
                    style: YfType.caption.copyWith(color: v.jam > 90 ? p.warn : p.inkSoft),
                  ),
                ],
              ),
            ),
          ),
          if (side)
            const SizedBox.square(dimension: 54)
          else
            ValueListenableBuilder(
              valueListenable: _sheet.rest,
              builder: (context, r, _) => _Round(
                icon: r == SheetRest.low ? Ph.caretUp : Ph.caretDown,
                label: r == SheetRest.low ? w('More') : w('Less'),
                onTap: () => _sheet.go(r == SheetRest.low ? SheetRest.half : SheetRest.low),
              ),
            ),
        ],
      ),
      children: [
        _Actions(view: v, onStop: () => _addStop(v), onWhole: whole),
        if (tale != null)
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(tale.spot.title, style: YfType.strong.copyWith(color: p.ink)),
                Text(tale.text, style: YfType.body.copyWith(color: p.ink)),
                if (tale.from.isNotEmpty)
                  Text(
                    w('{name}, CC BY-SA 4.0', {'name': tale.from}),
                    style: YfType.caption.copyWith(color: p.inkSoft),
                  ),
              ],
            ),
          ),
        if (v.stopsLeft.isNotEmpty)
          YfCard.rows([
            for (final (i, s) in v.stopsLeft.indexed)
              YfRow(
                icon: Ph.mapPin,
                title: s.title,
                trailing: i > 0
                    ? null
                    : YfIconButton(
                        icon: Ph.x,
                        label: w('Leave {place} out', {'place': s.title}),
                        onTap: ref.read(guideProvider.notifier).skipStop,
                      ),
              ),
          ]),
        _Steps(view: v),
        if (v.way.about.by.motor && !ref.watch(trafficProvider).known)
          YfCard(
            child: YfRow(
              icon: Ph.trafficCone,
              title: w('yfgo knows no traffic'),
              detail: w('With a free key of TomTom it does'),
              onTap: () => context.push('/keys'),
            ),
          ),
      ],
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => YfPress(
    onTap: onTap,
    label: label,
    radius: 18,
    color: context.yf.surface,
    child: SizedBox.square(dimension: 54, child: Icon(icon, size: 22, color: context.yf.ink)),
  );
}

/// What floats over the map while driving.
class _OnTheMap extends ConsumerWidget {
  const _OnTheMap({required this.page, required this.view, required this.top});
  final GuideMap page;
  final GuideView view;
  final double top;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(amountsProvider), n = view.now, safe = MediaQuery.paddingOf(context);
    final wide = MapPage.atSide(MediaQuery.sizeOf(context));
    final alert = AlertPill.next(n?.ahead ?? const []);
    return LayoutBuilder(
      builder: (context, box) => ValueListenableBuilder(
        valueListenable: page.following,
        builder: (context, on, _) => Stack(
          children: [
            if (on)
              Positioned(
                left: box.maxWidth / 2 - 27,
                top: (top + box.maxHeight) / 2 - 27,
                child: MeSign(tilt: page.tiltOf(view), pale: n?.guessed ?? false),
              ),
            Positioned(
              left: 10 + (wide ? 0 : safe.left),
              right: 10 + safe.right,
              top: safe.top + 10,
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: FloatingCard(
                    radius: 26,
                    child: TurnCard(view: view, onTap: ref.read(guideProvider.notifier).sayAgain),
                  ),
                ),
              ),
            ),
            if (n != null && view.way.travel != Travel.walk)
              Positioned(
                left: 12,
                bottom: 40,
                child: SpeedCard(now: n, amounts: m),
              ),
            Positioned(
              right: 12 + safe.right,
              bottom: 12,
              child: RoundButton(
                icon: PhFill.navigationArrow,
                on: on,
                label: on ? w('Whole way') : w('Back to me'),
                onTap: on ? page.whole : page.follow,
              ),
            ),
            Positioned(
              left: 112,
              right: 74 + safe.right,
              bottom: 40,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (view.looking)
                    NotePill(icon: Ph.path, text: w('Looking for a new way'))
                  else if (view.failure case final f? when n?.offWay ?? false)
                    NotePill(icon: Ph.warning, text: f.say)
                  else if (n?.guessed ?? false)
                    NotePill(icon: Ph.gpsSlash, text: w('No position, counting on')),
                  if (alert != null) AlertPill(alert, amounts: m),
                ],
              ),
            ),
            if (box.maxHeight > 420)
              Positioned(
                left: 12,
                right: 12,
                bottom: 140,
                child: Center(child: PauseCard(view: view)),
              ),
          ],
        ),
      ),
    );
  }
}

/// What helps on the way, one tap each.
class _Actions extends ConsumerWidget {
  const _Actions({required this.view, required this.onStop, required this.onWhole});
  final GuideView view;
  final VoidCallback onStop, onWhole;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, motor = view.way.about.by.motor, tales = ref.watch(talesProvider.select((t) => t.on));
    final speaker = ref.watch(setting(speakerSetting)), level = ref.watch(setting(levelSetting));
    final quiet = speaker == 'silent' || level == 'nothing';
    final all = [
      (quiet ? Ph.speakerSlash : Ph.speakerHigh, w('Voice'), () => context.push('/guide/voice')),
      if (!motor && hasPage(ref, '/walk/guide'))
        (
          tales ? PhFill.headphones : Ph.headphones,
          tales ? w('Stories on') : w('Stories'),
          () => ref.read(talesProvider.notifier).tell(!tales),
        ),
      if (view.way.travel == Travel.walk && (Platform.isAndroid || Platform.isIOS))
        (Ph.camera, w('Camera'), () => context.push('/guide/camera')),
      (Ph.plus, w('Add a stop'), onStop),
      (Ph.mapTrifold, w('Whole way'), onWhole),
      if (motor)
        (Ph.letterCircleP, w('Parking'), () => context.push('/parking', extra: view.going.then ?? view.going.to)),
      if (hasPage(ref, '/rain')) (Ph.cloudRain, w('Rain'), () => context.push('/rain', extra: view.way)),
      if (motor) (Ph.carProfile, w('Car screen'), () => context.push('/car')),
      if (motor && (Platform.isAndroid || Platform.isIOS)) (Ph.record, w('Recorder'), () => context.push('/recorder')),
      if (hasPage(ref, '/share')) (Ph.broadcast, w('Share trip'), () => context.push('/share')),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final big = MediaQuery.textScalerOf(context).scale(10) / 10, each = 82 * big;
        final n = (box.maxWidth / each).floor().clamp(2, 4);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (icon, text, onTap) in all)
              YfPress(
                onTap: onTap,
                radius: YfRadii.quiet,
                color: p.surface,
                child: SizedBox(
                  width: (box.maxWidth - 8 * (n - 1)) / n,
                  height: 46 + 30 * big,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 6,
                    children: [
                      Icon(icon, size: 22, color: p.ink),
                      Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: YfType.small.copyWith(color: p.ink),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// All turns that are still ahead.
class _Steps extends ConsumerWidget {
  const _Steps({required this.view});
  final GuideView view;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, m = ref.watch(amountsProvider), n = view.now;
    final steps = view.way.steps.skip(n?.turn.index ?? 0).take(12).toList();
    return YfCard(
      child: Column(
        spacing: 12,
        children: [
          for (final s in steps)
            Row(
              spacing: 14,
              children: [
                Icon(turnIcon(s.act), size: 22, color: p.accentText),
                Expanded(
                  child: Text(stepWords(s), style: YfType.strong.copyWith(color: p.ink)),
                ),
                Text(
                  m.way((s.metres - (n?.gone ?? 0)).clamp(0, double.infinity).toDouble()),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// At the target: the walk from the car, where it stands, and the end.
class _Arrived extends ConsumerWidget {
  const _Arrived({required this.view, required this.onDone});
  final GuideView view;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(amountsProvider), then = view.going.then, car = ref.watch(parkedProvider);
    final motor = view.way.about.by.motor;
    return MapPage(
      head: PageTop(w('You are there'), onBack: onDone),
      bottom: then == null
          ? YfPrimaryButton(label: w('Done'), icon: Ph.check, onTap: onDone)
          : YfPrimaryButton(
              label: w('Walk to {place}', {'place': then.title}),
              icon: Ph.personSimpleWalk,
              onTap: () => _walk(context, ref, then),
            ),
      children: [
        YfCard(
          child: YfRow(
            icon: Ph.flagCheckered,
            title: view.going.to.title,
            detail: view.now == null
                ? null
                : w('{way} in {time}', {
                    'way': m.way(view.now!.gone),
                    'time': m.time((view.now!.arrive - view.since).clamp(60, 1 << 30).toDouble()),
                  }),
          ),
        ),
        if (motor)
          YfCard(
            child: YfRow(
              icon: Ph.letterCircleP,
              title: car == null ? w('Remember where I parked') : w('Your car is kept here'),
              detail: w('Floor, photo and the meter'),
              onTap: () {
                if (car == null) {
                  final at = ref.read(meProvider).at;
                  if (at != null) ref.read(parkedProvider.notifier).here(at);
                }
                context.push('/parked');
              },
            ),
          ),
      ],
    );
  }

  Future<void> _walk(BuildContext context, WidgetRef ref, Spot to) async {
    final at = ref.read(meProvider).at ?? view.going.to.at;
    final guide = ref.read(guideProvider.notifier);
    try {
      final l = await ref.read(wayFinderProvider).find(WayAsk(stops: [at, to.at], by: YfBy.walk, most: 1), YfStop());
      await guide.start(Going(way: l.first, to: to));
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (context.mounted) showYfToast(context, e.say);
    }
  }
}
