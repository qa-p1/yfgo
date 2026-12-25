import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import 'core/sheet/covered.dart';
import 'core/sheet/map_page.dart';
import 'core/words/words.dart';
import 'desk/desk.dart';
import 'map/chrome.dart';
import 'map/yf_map.dart';
import 'router.dart';

/// The map, the page over it, and the bar: at the bottom on a phone, a rail at the side when the window is wide.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.at, required this.child});
  final String at;
  final Widget child;

  static const barHeight = 58.0, railWidth = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = MediaQuery.sizeOf(context), safe = MediaQuery.paddingOf(context);
    final side = MapPage.atSide(size), root = roots.indexOf(at);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bar = !side && root >= 0 && !keyboard;
    final rail = side && !at.startsWith('/guide') && at != '/car' ? railWidth + safe.left : 0.0;
    return Bars(
      bottom: bar ? barHeight + safe.bottom : 0,
      side: rail,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: context.yf.bg,
        body: Stack(
          children: [
            const Positioned.fill(child: YfMap()),
            Positioned.fill(child: MapChrome(at: at)),
            Positioned.fill(
              child: Desk(at: at, onRoot: (i) => goRoot(context, i), child: child),
            ),
            if (bar) Positioned(left: 0, right: 0, bottom: 0, child: BottomBar(index: root)),
            if (rail > 0)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: rail,
                child: _Rail(index: root),
              ),
          ],
        ),
      ),
    );
  }
}

const _icons = [
  (Ph.mapTrifold, PhFill.mapTrifold, 'Map'),
  (Ph.compass, PhFill.compass, 'Around'),
  (Ph.bookmarkSimple, PhFill.bookmarkSimple, 'Saved'),
  (Ph.suitcaseRolling, PhFill.suitcaseRolling, 'Trips'),
  (Ph.user, PhFill.user, 'You'),
];

/// Icons only, with words for screen readers.
class BottomBar extends StatelessWidget {
  const BottomBar({super.key, required this.index});
  final int index;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.yf.bg,
    child: Padding(
      padding: EdgeInsets.fromLTRB(14, 4, 14, 8 + MediaQuery.paddingOf(context).bottom),
      child: Stack(
        children: [
          // The light behind the open place slides to the next one.
          Positioned.fill(
            child: AnimatedAlign(
              alignment: AlignmentDirectional(-1 + index * 2 / (_icons.length - 1), 0),
              duration: context.yfCalm ? Duration.zero : const Duration(milliseconds: 320),
              curve: YfMotion.spring,
              child: FractionallySizedBox(
                widthFactor: 1 / _icons.length,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: context.yf.accentSoft, borderRadius: BorderRadius.circular(17)),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final (i, x) in _icons.indexed)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: _Item(icon: x, on: i == index, bare: true, onTap: () => goRoot(context, i)),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Item extends StatelessWidget {
  const _Item({required this.icon, required this.on, required this.onTap, this.bare = false});
  final (IconData, IconData, String) icon;
  final bool on;

  /// The light behind it is drawn by the bar.
  final bool bare;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return Semantics(
      selected: on,
      child: YfPress(
        onTap: onTap,
        label: w(icon.$3),
        radius: 17,
        color: on && !bare ? p.accentSoft : null,
        haptic: true,
        child: SizedBox(
          height: 46,
          child: Center(
            child: TweenAnimationBuilder(
              // The sign that was chosen grows a little and comes back.
              key: ValueKey(on),
              tween: Tween<double>(begin: on ? 0.8 : 1, end: 1),
              duration: context.yfCalm ? Duration.zero : const Duration(milliseconds: 300),
              curve: YfMotion.spring,
              builder: (context, s, child) => Transform.scale(scale: s, child: child),
              child: Icon(on ? icon.$2 : icon.$1, size: 24, color: on ? p.accentText : p.inkSoft),
            ),
          ),
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.index});
  final int index;

  @override
  Widget build(BuildContext context) => Material(
    color: context.yf.bg,
    child: SafeArea(
      right: false,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: Column(
                  spacing: 6,
                  children: [
                    if (box.maxHeight > 420)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: FittedBox(child: YfWordmark('yfgo', size: 22)),
                      ),
                    for (final (i, x) in _icons.indexed)
                      SizedBox(
                        width: 48,
                        child: _Item(icon: x, on: i == index, onTap: () => goRoot(context, i)),
                      ),
                    const Spacer(),
                    SizedBox(
                      width: 48,
                      child: _Item(
                        icon: const (Ph.squaresFour, PhFill.squaresFour, 'All tools'),
                        on: false,
                        onTap: () => openEntry(context, '/tools'),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      child: _Item(
                        icon: const (Ph.downloadSimple, PhFill.downloadSimple, 'Offline maps'),
                        on: false,
                        onTap: () => openEntry(context, '/offline'),
                      ),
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
