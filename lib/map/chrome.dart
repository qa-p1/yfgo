import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/settings.dart';
import '../core/sheet/covered.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import 'hands.dart';
import 'layers/layer.dart';
import 'looks/look.dart';
import 'lost.dart';
import 'scale_bar.dart';
import 'taps.dart';
import 'tiles.dart';
import 'yf_map.dart';

/// What always floats over the map: layers and the compass at the top right, "where am I" above the sheet, and the credit.
/// Nothing is ever added here.
class MapChrome extends ConsumerWidget {
  /// What a page lays over the map and under its buttons: the second map of comparing.
  static final ValueNotifier<Widget?> under = ValueNotifier(null);

  /// How fast you are, at the lower left. Guidance gives it.
  static Widget? speed;

  const MapChrome({super.key, required this.at});

  /// The page that is open. Guidance has its own buttons.
  final String at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hands = ref.watch(mapProvider), safe = MediaQuery.paddingOf(context);
    final own = at.startsWith('/guide') || at.startsWith('/car');
    final wide = MapPage.atSide(MediaQuery.sizeOf(context));
    return ValueListenableBuilder(
      valueListenable: Covered.now,
      builder: (context, c, _) {
        // Under a full sheet there is no room, and nothing to see.
        final room = MediaQuery.sizeOf(context).height - c.bottom - c.top - safe.top;
        return Stack(
          children: [
            ValueListenableBuilder(
              valueListenable: under,
              builder: (context, w, _) => Positioned.fill(child: w ?? const SizedBox.shrink()),
            ),
            MapTaps(at: at),
            if (!own && room > 200)
              PositionedDirectional(
                start: c.left + 16,
                // Under the weather, which has the corner.
                top: c.top + safe.top + 64,
                child: ScaleBar(hands: hands),
              ),
            if (!own) const Positioned.fill(child: LostArrows()),
            if (!own && ref.watch(setting(edgeSetting)))
              Positioned(
                right: 0,
                top: c.top + safe.top + 130,
                bottom: c.bottom + 80,
                child: EdgeZoom(hands: hands),
              ),
            PositionedDirectional(
              start: c.left + 12,
              bottom: c.bottom + (wide ? 12 + safe.bottom : 8),
              child: Opacity(opacity: room > 40 ? 1 : 0, child: const Credit()),
            ),
            if (!own && room > 200)
              PositionedDirectional(
                start: c.left + 12,
                bottom: c.bottom + (wide ? 12 + safe.bottom : 8) + 32,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    ?speed,
                    NoMapHere(hands: hands),
                  ],
                ),
              ),
            if (!own) ...[
              Positioned(
                right: 12 + safe.right,
                top: c.top + safe.top + 12,
                child: _Hide(
                  when: room < 190,
                  child: Column(
                    spacing: 10,
                    children: [
                      RoundButton(icon: Ph.stack, label: w('Layers'), onTap: () => context.push('/layers')),
                      _Compass(hands: hands),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 12 + safe.right,
                bottom: c.bottom + (wide ? 12 + safe.bottom : 12),
                child: _Hide(
                  when: room < 130,
                  child: Column(
                    spacing: 10,
                    children: [
                      if (wide) _ZoomButtons(hands: hands),
                      _WhereAmI(hands: hands),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Hide extends StatelessWidget {
  const _Hide({required this.when, required this.child});
  final bool when;
  final Widget child;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: when,
    child: ExcludeSemantics(
      excluding: when,
      child: AnimatedOpacity(opacity: when ? 0 : 1, duration: YfMotion.quick, child: child),
    ),
  );
}

/// A round button that floats over the map.
class RoundButton extends StatelessWidget {
  const RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.on = false,
    this.turn = 0,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool on;
  final double turn;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return FloatingCard(
      child: YfPress(
        onTap: onTap,
        label: label,
        radius: 17,
        color: p.surface,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Transform.rotate(
              angle: turn,
              child: Icon(icon, size: 22, color: on ? p.accent : p.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// The soft shadow of everything that floats over the map.
class FloatingCard extends StatelessWidget {
  const FloatingCard({super.key, required this.child, this.radius = 17});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: [
        BoxShadow(
          color: context.yf.ink.withValues(alpha: context.yf.isDark ? 0 : 0.17),
          blurRadius: 22,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    child: child,
  );
}

class _Compass extends StatelessWidget {
  const _Compass({required this.hands});
  final MapHands hands;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: hands.bearing,
    builder: (context, b, _) {
      return RoundButton(
        icon: Ph.compass,
        label: w('Turn the map to the north'),
        turn: -b * 3.14159265 / 180,
        onTap: () {
          hands.follow.value = Follow.off;
          final cam = hands.cam.value;
          if (cam != null) hands.glide(cam.at, bearing: 0, pitch: 0, time: 320);
        },
      );
    },
  );
}

class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons({required this.hands});
  final MapHands hands;
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    Widget b(IconData i, String l, double by) => YfPress(
      onTap: () => hands.zoomBy(by),
      label: l,
      radius: 17,
      child: SizedBox.square(
        dimension: 48,
        child: Center(child: Icon(i, size: 20, color: p.ink)),
      ),
    );
    return FloatingCard(
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(17),
        child: Column(children: [b(Ph.plus, w('Closer'), 1), b(Ph.minus, w('Further'), -1)]),
      ),
    );
  }
}

/// Once to centre, twice to turn the map the way you look, three times for a tilted view.
class _WhereAmI extends ConsumerWidget {
  const _WhereAmI({required this.hands});
  final MapHands hands;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ValueListenableBuilder(
    valueListenable: hands.follow,
    builder: (context, f, _) => RoundButton(
      icon: switch (f) {
        Follow.off => Ph.gpsFix,
        Follow.centre => PhFill.gpsFix,
        _ => PhFill.navigationArrow,
      },
      on: f != Follow.off,
      label: switch (f) {
        Follow.off => w('Where am I'),
        Follow.centre => w('Turn the map the way I look'),
        Follow.turn => w('Tilt the map'),
        Follow.tilt => w('Stop following'),
      },
      onTap: () async {
        final me = ref.read(meProvider);
        if (me.no != NoHere.none) {
          final no = await ref.read(meProvider.notifier).ask();
          if (!context.mounted) return;
          if (no != NoHere.none) return showNoHere(context, ref, no);
        }
        final at = ref.read(meProvider).at;
        if (at == null) {
          if (context.mounted) showYfToast(context, w('Looking for where you are.'));
          hands.follow.value = Follow.centre;
          return;
        }
        hands.follow.value = switch (f) {
          Follow.off => Follow.centre,
          Follow.centre => Follow.turn,
          Follow.turn => Follow.tilt,
          Follow.tilt => Follow.off,
        };
        if (f == Follow.tilt) await hands.fly(at, bearing: 0, pitch: 0);
      },
    ),
  );
}

/// Says calmly why there is no location, and what helps.
/// Why the map does not know where you are, calmly.
String sayNoHere(NoHere no) => switch (no) {
  NoHere.off => w('The location of this device is switched off.'),
  NoHere.refused => w('yfgo may not see where you are. Everything else works.'),
  NoHere.refusedForGood => w('The settings of this device keep your location from yfgo.'),
  _ => w('This device does not know where it is. Search for a place, or move the map there.'),
};

void showNoHere(BuildContext context, WidgetRef ref, NoHere no) => showYfToast(
  context,
  sayNoHere(no),
  action: no == NoHere.off || no == NoHere.refusedForGood ? w('Settings') : null,
  onAction: () => ref.read(meProvider.notifier).openSettings(),
);

/// Stands on the map while nobody can give it: what is wrong, and one thing that helps.
class NoMapHere extends StatelessWidget {
  const NoMapHere({super.key, required this.hands});
  final MapHands hands;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([MapTiles.missing, hands.resting]),
    builder: (context, _) => MapTiles.missing.value != null && MapTiles.holds(MapTiles.missing.value!, hands.middle)
        ? FloatingCard(
            radius: 18,
            child: YfPress(
              onTap: () => context.push('/offline'),
              radius: 18,
              color: context.yf.surface,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: YfSize.minTap, maxWidth: 260),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 10,
                    children: [
                      Icon(Ph.cloudSlash, size: 20, color: context.yf.inkSoft),
                      Flexible(
                        child: Text(
                          w('The map cannot be loaded here now. Saved maps always work.'),
                          style: YfType.small.copyWith(color: context.yf.ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}

/// "© OpenStreetMap", always readable. A tap shows all sources.
class Credit extends ConsumerWidget {
  const Credit({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf;
    final all = [
      '© OpenStreetMap',
      if (Look.of(ref.watch(setting(lookSetting))).satellite) 'Sentinel-2 by EOX',
      ...ref.watch(layerCredits),
    ];
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.push('/sources'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 14, 14, 4),
          child: DecoratedBox(
            decoration: BoxDecoration(color: p.surface.withValues(alpha: 0.86), borderRadius: BorderRadius.circular(9)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(all.toSet().join(', '), style: YfType.small.copyWith(color: p.ink)),
            ),
          ),
        ),
      ),
    );
  }
}
