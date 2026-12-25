import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/clock.dart';
import '../core/errors.dart';
import '../core/location.dart';
import '../core/open.dart';
import '../core/point.dart';
import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/on_map.dart';
import '../world/drawing.dart';
import 'parts.dart';
import 'poster_page.dart';
import 'wall.dart';

/// Your city as a quiet background that follows the light of the day.
class WallPage extends ConsumerStatefulWidget {
  const WallPage({super.key, this.spot});
  final Spot? spot;
  @override
  ConsumerState<WallPage> createState() => _WallPageState();
}

class _WallPageState extends ConsumerState<WallPage> with OnMap {
  late Point _at = widget.spot?.at ?? ref.read(meProvider).at ?? hands.middle;
  double _metres = 4000;
  int? _hour;
  Drawing? _d;
  AppFailure? _failure;
  bool _busy = false;
  Timer? _wait;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _bring() : null);
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Size get _dots => screenDots();
  int get _when => _hour == null ? Clock.unix : Clock.unix ~/ 86400 * 86400 + (_hour! * 3600 - _at.$1 * 240).round();

  Future<void> _bring() async {
    final run = ++_run;
    unawaited(hands.fly(_at, zoom: 14.5 - math.log(_metres / 2000) / math.ln2, pitch: 0));
    setState(() => _failure = null);
    try {
      final d = await Drawing.bring(_at, _metres, _dots.width / _dots.height);
      if (mounted && run == _run) setState(() => _d = d);
    } on Object catch (e) {
      if (mounted && run == _run) setState(() => _failure = AppFailure.of(e));
    }
  }

  @override
  void drawOnMap() {}

  @override
  bool onMapTap(MapTap tap) {
    _at = tap.at;
    _bring();
    return true;
  }

  Future<void> _use({required bool put}) async {
    final d = _d;
    if (d == null) return;
    setState(() => _busy = true);
    try {
      final f = await drawWall(d, lightAt(_at, _when), _dots);
      if (put) {
        await hang(f);
        if (mounted) showYfToast(context, w('It is your background now.'));
      } else if (mounted) {
        await sendOut(context, files: [f.path]);
      }
    } on Object catch (e) {
      if (mounted) showYfToast(context, AppFailure.of(e).say);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf,
        a = ref.watch(amountsProvider),
        d = _d,
        dots = _dots,
        on = ref.watch(setting(wallSetting)).isNotEmpty;
    final plan = Plan(wide: 100, high: 100 * dots.height / dots.width, look: lightAt(_at, _when), framed: false);
    return MapPage(
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          PageTop(w('Wallpaper')),
          Text(w('Tap the map to choose the middle.'), style: YfType.body.copyWith(color: p.inkSoft)),
        ],
      ),
      bottom: Row(
        spacing: 8,
        children: [
          if (canHang)
            Expanded(
              child: YfPrimaryButton(
                label: w('Use it'),
                icon: Ph.image,
                busy: _busy,
                onTap: d == null || _busy ? null : () => _use(put: true),
              ),
            ),
          Expanded(
            child: canHang
                ? YfQuietButton(
                    label: w('Save or send'),
                    icon: Ph.export,
                    onPage: true,
                    onTap: d == null || _busy ? null : () => _use(put: false),
                  )
                : YfPrimaryButton(
                    label: w('Save or send'),
                    icon: Ph.export,
                    busy: _busy,
                    onTap: d == null || _busy ? null : () => _use(put: false),
                  ),
          ),
        ],
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: dots.width > dots.height ? 340 : 150),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(YfRadii.card),
              child: AspectRatio(
                aspectRatio: dots.width / dots.height,
                child: d == null
                    ? ColoredBox(
                        color: p.raised,
                        child: Center(
                          child: Text(
                            _failure?.say ?? w('Drawing the streets …'),
                            textAlign: TextAlign.center,
                            style: YfType.body.copyWith(color: p.inkSoft),
                          ),
                        ),
                      )
                    : RepaintBoundary(child: CustomPaint(painter: PlanPainter(plan, d))),
              ),
            ),
          ),
        ),
        if (_failure != null) YfQuietButton(label: w('Try again'), onPage: true, onTap: _bring),
        YfChips<int>(
          value: _hour ?? -1,
          choices: [
            YfChoice(-1, w('Now')),
            YfChoice(6, w('Morning')),
            YfChoice(12, w('Noon')),
            YfChoice(18, w('Evening')),
            YfChoice(0, w('Night')),
          ],
          onChanged: (x) => setState(() => _hour = x < 0 ? null : x),
        ),
        Slide(
          label: w('How much of it'),
          value: math.log(_metres),
          min: math.log(800),
          max: math.log(20000),
          say: (v) => a.way(math.exp(v)),
          onChanged: (v) {
            setState(() => _metres = math.exp(v));
            _wait?.cancel();
            _wait = Timer(const Duration(milliseconds: 350), _bring);
          },
        ),
        if (canHang)
          YfCard.rows([
            YfSwitchRow(
              icon: Ph.sun,
              title: w('Follow the light of the day'),
              detail: w('A new one every hour while yfgo is open'),
              value: on,
              onChanged: (x) {
                ref
                    .read(settingsProvider.notifier)
                    .put(
                      wallSetting,
                      x ? '${_at.$1.toStringAsFixed(5)} ${_at.$2.toStringAsFixed(5)} ${_metres.round()}' : '',
                    );
              },
            ),
          ])
        else
          Text(
            w('An iPhone does not let apps change its background. Save the picture, then choose it in Photos.'),
            style: YfType.caption.copyWith(color: p.inkSoft),
          ),
      ],
    );
  }
}
