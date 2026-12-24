import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/guide.dart';
import '../core/settings.dart';
import '../core/sheet/covered.dart';
import '../core/ui/colours.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../map/looks/way_colours.dart';
import '../map/on_map.dart';
import '../map/yf_map.dart';
import '../search/search.dart';
import '../world/ways.dart';
import 'guide_map.dart';
import 'guide_service.dart';
import 'parts.dart';
import 'voice.dart';

/// For a phone in a holder: dark, large words, four large buttons, upright and sideways. Mirrored it can lie under the
/// windscreen at night.
class CarPage extends ConsumerStatefulWidget {
  const CarPage({super.key});
  @override
  ConsumerState<CarPage> createState() => _CarPageState();
}

class _CarPageState extends ConsumerState<CarPage> with OnMap, GuideMap {
  bool _mirror = false;
  late final Night _night;

  @override
  void initState() {
    super.initState();
    _night = ref.read(nightProvider.notifier);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _night.set(on: true) : null);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    Covered.leave(this);
    final night = _night;
    Future.microtask(() => night.set(on: false));
    super.dispose();
  }

  Future<void> _addStop(GuideView v) async {
    final (at, i) = v.way.at(v.now?.gone ?? 0);
    final s = await Search.along(
      context,
      AlongAsk(line: [at, ...v.way.line.skip(i)], to: v.going.to.at, by: v.way.about.by, pick: true),
    );
    if (s != null) await ref.read(guideProvider.notifier).goBy(s);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(guideProvider, (_, v) => show(v));
    final v = ref.watch(guideProvider), dark = coloursOf(ref.watch(setting(colourSetting))).$2;
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    final wide = size.width > size.height * 1.6;
    // The part of the map that is free: right of the words when it lies sideways, between them and the buttons when not.
    final left = wide ? size.width * 0.46 : 0.0,
        bottom = wide ? 0.0 : 104.0 + safe.bottom,
        top = wide ? size.height * 0.36 : size.height * 0.44;
    if (ModalRoute.isCurrentOf(context) ?? true) {
      Covered.take(this);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? Covered.set(this, EdgeInsets.only(left: left, bottom: bottom, top: top)) : null,
      );
    }
    return Theme(
      data: yfTheme(dark),
      child: Builder(
        builder: (context) {
          final p = context.yf;
          if (v == null || v.arrived) {
            return ColoredBox(
              color: p.bg,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 24,
                  children: [
                    Text(
                      v == null ? w('No guidance is running') : w('You are there'),
                      style: YfType.display.copyWith(color: p.ink),
                      textAlign: TextAlign.center,
                    ),
                    _Big(icon: Ph.x, label: w('Close'), onTap: () => Navigator.of(context).maybePop()),
                  ],
                ),
              ),
            );
          }
          if (_mirror) return _Mirror(view: v, onTap: () => setState(() => _mirror = false));
          final n = v.now, m = ref.watch(amountsProvider);
          final quiet = ref.watch(setting(speakerSetting)) == 'silent';
          final buttons = [
            _Big(icon: Ph.x, label: w('Close'), onTap: () => Navigator.of(context).maybePop()),
            _Big(
              icon: quiet ? Ph.speakerSlash : Ph.speakerHigh,
              label: quiet ? w('Speak') : w('Quiet'),
              onTap: () => _speak(quiet),
            ),
            _Big(icon: Ph.plus, label: w('Add a stop'), onTap: () => _addStop(v)),
            _Big(icon: Ph.flipHorizontal, label: w('Mirror'), onTap: () => setState(() => _mirror = true)),
          ];
          final arrive = Text.rich(
            TextSpan(
              text: m.hour(v.arrive),
              style: YfType.headline.copyWith(color: p.ink),
              children: [
                TextSpan(
                  text: '  ${m.time(v.secondsLeft)}, ${m.way(v.left)}',
                  style: YfType.title.copyWith(color: p.inkSoft),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
          final speed = n == null || v.way.travel == Travel.walk ? null : SpeedCard(now: n, amounts: m, large: true);
          final alert = AlertPill.next(n?.ahead ?? const []);
          final card = FloatingCard(
            radius: 30,
            child: TurnCard(view: v, large: true, onTap: ref.read(guideProvider.notifier).sayAgain),
          );
          final sign = ValueListenableBuilder(
            valueListenable: following,
            builder: (context, on, _) => on
                ? Positioned(
                    left: left + (size.width - left) / 2 - 27,
                    top: (top + size.height - bottom) / 2 - 27,
                    child: MeSign(tilt: tiltOf(v), pale: n?.guessed ?? false),
                  )
                : Positioned(
                    right: 16 + safe.right,
                    top: size.height * 0.45,
                    child: _Big(icon: PhFill.navigationArrow, label: w('Back to me'), onTap: follow),
                  ),
          );
          return wide
              ? Stack(
                  children: [
                    sign,
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: left,
                      child: ColoredBox(
                        color: p.bg,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(14 + safe.left, 14 + safe.top, 14, 14 + safe.bottom),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Flexible(
                                flex: 5,
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.topLeft,
                                    child: SizedBox(width: left - 28 - safe.left, child: card),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                spacing: 14,
                                children: [
                                  if (speed != null) FittedBox(child: SizedBox(width: 126, child: speed)),
                                  Expanded(child: alert == null ? arrive : AlertPill(alert, amounts: m)),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(spacing: 10, children: [for (final b in buttons) Expanded(child: b)]),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Stack(
                  children: [
                    sign,
                    Positioned(left: 10, right: 10, top: safe.top + 10, child: card),
                    if (speed != null) Positioned(left: 14, bottom: bottom + 68, child: speed),
                    if (alert != null)
                      Positioned(
                        left: 150,
                        right: 14,
                        bottom: bottom + 74,
                        child: AlertPill(alert, amounts: m, large: true),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ColoredBox(
                        color: p.bg,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(14, 12, 14, 14 + safe.bottom),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 12,
                            children: [
                              arrive,
                              Row(spacing: 10, children: [for (final b in buttons) Expanded(child: b)]),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
        },
      ),
    );
  }

  /// Who spoke before comes back.
  void _speak(bool quiet) {
    final s = ref.read(settingsProvider.notifier);
    if (quiet) {
      s.put(speakerSetting, s.get(_before));
    } else {
      s
        ..put(_before, s.get(speakerSetting))
        ..put(speakerSetting, 'silent');
    }
  }

  static const _before = Setting('guide.voice.before', 'system');
}

/// 72 px high at least, so it is hit without looking twice.
class _Big extends StatelessWidget {
  const _Big({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => YfPress(
    onTap: onTap,
    label: label,
    radius: 22,
    color: context.yf.surface,
    haptic: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 72, minHeight: 72),
      child: Center(widthFactor: 1, heightFactor: 1, child: Icon(icon, size: 34, color: context.yf.ink)),
    ),
  );
}

/// Only the turn and the speed, black and mirrored: laid under the windscreen it is read in the glass.
class _Mirror extends ConsumerWidget {
  const _Mirror({required this.view, required this.onTap});
  final GuideView view;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = view.now, m = ref.watch(amountsProvider), p = context.yf;
    final YfTurn? t = n?.turn;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        button: true,
        label: w('Mirror off'),
        child: ColoredBox(
          color: mirrorBlack,
          child: Transform.scale(
            scaleX: -1,
            child: Center(
              child: FittedBox(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Row(
                    spacing: 40,
                    children: [
                      if (t != null) RoundTurn(step: t.step, size: 190, colour: p.accent),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.way(t?.metres ?? 0), style: YfType.big.copyWith(color: p.ink, fontSize: 92)),
                          Text(
                            '${m.speed((n?.speed ?? 0) / 3.6)} ${m.speedWord}'
                            '${n?.limit == null ? '' : '  /  ${m.speed(n!.limit! / 3.6)}'}',
                            style: YfType.display.copyWith(color: n?.tooFast ?? false ? p.warn : p.inkSoft),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
