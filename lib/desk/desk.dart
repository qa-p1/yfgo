import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/log.dart';
import '../core/opened.dart';
import '../core/point.dart';
import '../core/sheet/covered.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import 'command.dart';
import 'tabs.dart';

final bool isDesk = Platform.isLinux || Platform.isMacOS || Platform.isWindows;

/// What the keys do, for the list of them. The first word is the key.
List<(String, String)> keyList() {
  final c = Platform.isMacOS ? '⌘' : 'Ctrl';
  return [
    ('$c K', 'A place, a page or a tool'),
    ('/', 'Search'),
    ('Esc', 'Back'),
    ('1 to 5', 'Map, around, saved, trips, you'),
    ('← ↑ → ↓', 'Move the map'),
    ('+ −', 'Closer and further'),
    ('[ ]', 'Turn the map'),
    ('N', 'North up'),
    ('L', 'Where am I'),
    ('M', 'Layers'),
    ('D', 'Directions'),
    ('$c T', 'One more map'),
    ('$c Tab', 'The next map'),
    ('$c W', 'Close this map'),
    ('$c P', 'Print the map'),
    ('$c ⇧ C', 'Copy a link to what you see'),
    ('?', 'All keys'),
  ];
}

/// What makes a computer more than a large phone: keys for everything, files that are dropped on it, and several maps. It lies
/// between the shell and its page, and does nothing on a phone without a keyboard.
class Desk extends ConsumerStatefulWidget {
  const Desk({super.key, required this.at, required this.child, required this.onRoot});
  final String at;
  final Widget child;
  final void Function(int place) onRoot;

  @override
  ConsumerState<Desk> createState() => _DeskState();
}

class _DeskState extends ConsumerState<Desk> {
  bool _over = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    final router = GoRouter.of(context);
    ref.read(tabsProvider.notifier)
      ..pages = (() => router.routerDelegate.currentConfiguration)
      ..show = (page) => page is RouteMatchList && page.isNotEmpty ? router.restore(page) : router.go('/');
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  MapHands get _hands => ref.read(mapProvider);

  void _push(String route) => widget.at == route.split('?').first ? null : context.push(route);

  void _copy() {
    final c = _hands.cam.value, m = c?.at ?? _hands.middle, z = (c?.zoom ?? 14).toStringAsFixed(1);
    final lat = m.$2.toStringAsFixed(5), lon = m.$1.toStringAsFixed(5);
    Clipboard.setData(ClipboardData(text: 'https://www.openstreetmap.org/#map=$z/$lat/$lon'));
    showYfToast(context, w('The link is copied.'));
  }

  Future<void> _me() async {
    final me = ref.read(meProvider);
    if (me.no != NoHere.none) await ref.read(meProvider.notifier).ask();
    if (!mounted) return;
    final at = ref.read(meProvider).at;
    if (at == null)
      return showYfToast(
        context,
        w('This device does not know where it is. Search for a place, or move the map there.'),
      );
    await _hands.fly(at, zoom: 15.5, bearing: 0, pitch: 0);
  }

  void _by(double x, double y) {
    final c = _hands.cam.value;
    if (c == null) return;
    _hands.follow.value = Follow.off;
    final s = _hands.seen, wide = s.$3 - s.$1, high = s.$4 - s.$2;
    _hands.glide((c.at.$1 + wide * x, (c.at.$2 + high * y).clamp(-84.0, 84.0)), time: 180);
  }

  void _turn(double by) {
    final c = _hands.cam.value;
    if (c != null) _hands.glide(c.at, bearing: (c.bearing + by) % 360, time: 200);
  }

  List<DeskDeed> get _deeds {
    final c = Platform.isMacOS ? '⌘' : 'Ctrl', tabs = ref.read(tabsProvider.notifier);
    return [
      DeskDeed('One more map', Ph.plus, '$c T', tabs.add),
      DeskDeed('Print the map', Ph.printer, '$c P', () => _push('/print')),
      DeskDeed('Copy a link to what you see', Ph.link, '$c ⇧ C', _copy),
      DeskDeed('A list of addresses', Ph.listBullets, '', () => _push('/addresses')),
      DeskDeed('All keys', Ph.keyboard, '?', () => _push('/shortcuts')),
    ];
  }

  /// Whether somebody writes, so that a letter is a letter.
  bool get _writes {
    final c = FocusManager.instance.primaryFocus?.context;
    return c != null && (c.widget is EditableText || c.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  bool _key(KeyEvent e) {
    if (e is KeyUpEvent || !mounted) return false;
    final k = e.logicalKey, h = HardwareKeyboard.instance;
    final strong = Platform.isMacOS || Platform.isIOS ? h.isMetaPressed : h.isControlPressed;
    // Under a sheet or a small window the keys belong to that.
    final again = e is KeyRepeatEvent, small = !(ModalRoute.of(context)?.isCurrent ?? true);
    if (strong && !h.isAltPressed && !again) {
      if (k == LogicalKeyboardKey.keyK) {
        CommandField.open(context, _deeds);
        return true;
      }
      if (small) return false;
      final tabs = ref.read(tabsProvider.notifier);
      if (k == LogicalKeyboardKey.keyF && !_writes) return _did(() => _push('/search'));
      if (k == LogicalKeyboardKey.keyT) return _did(tabs.add);
      if (k == LogicalKeyboardKey.keyW && ref.read(tabsProvider).all.isNotEmpty) {
        return _did(() => tabs.close(ref.read(tabsProvider).now));
      }
      if (k == LogicalKeyboardKey.keyP) return _did(() => _push('/print'));
      if (k == LogicalKeyboardKey.keyC && h.isShiftPressed) return _did(_copy);
    }
    // The system keeps Command Tab for itself, so it is Control on every computer.
    if (k == LogicalKeyboardKey.tab && h.isControlPressed && !small) {
      return _did(() => ref.read(tabsProvider.notifier).step(h.isShiftPressed ? -1 : 1));
    }
    if (strong || h.isAltPressed || h.isControlPressed || h.isMetaPressed || small) return false;
    if (k == LogicalKeyboardKey.escape && !again) {
      if (_writes) {
        FocusManager.instance.primaryFocus?.unfocus();
        return true;
      }
      if (widget.at != '/' && !widget.at.startsWith('/guide')) {
        final router = GoRouter.of(context);
        return _did(() => router.canPop() ? router.pop() : router.go('/'));
      }
      return false;
    }
    if (_writes) return false;
    final f = FocusManager.instance.primaryFocus?.context;
    final slides = f != null && (f.widget is Slider || f.findAncestorWidgetOfExactType<Slider>() != null);
    final far = h.isShiftPressed ? 0.5 : 0.18;
    if (!slides) {
      if (k == LogicalKeyboardKey.arrowLeft) return _did(() => _by(-far, 0));
      if (k == LogicalKeyboardKey.arrowRight) return _did(() => _by(far, 0));
      if (k == LogicalKeyboardKey.arrowUp) return _did(() => _by(0, far));
      if (k == LogicalKeyboardKey.arrowDown) return _did(() => _by(0, -far));
    }
    final sign = e.character ?? '';
    if (sign == '+' || sign == '=' || k == LogicalKeyboardKey.numpadAdd) return _did(() => _hands.zoomBy(1));
    if (sign == '-' || k == LogicalKeyboardKey.numpadSubtract) return _did(() => _hands.zoomBy(-1));
    if (sign == '[') return _did(() => _turn(-15));
    if (sign == ']') return _did(() => _turn(15));
    if (again) return false;
    if (sign == '?') return _did(() => _push('/shortcuts'));
    if (sign == '/') return _did(() => _push('/search'));
    final digit = '12345'.indexOf(sign);
    if (sign.length == 1 && digit >= 0) return _did(() => widget.onRoot(digit));
    // By the key and not by the letter: they work with a Hindi or Russian keyboard, too.
    if (k == LogicalKeyboardKey.keyN) {
      final c = _hands.cam.value;
      return _did(() => c == null ? null : _hands.glide(c.at, bearing: 0, pitch: 0, time: 300));
    }
    if (k == LogicalKeyboardKey.keyL) return _did(() => unawaited(_me()));
    if (k == LogicalKeyboardKey.keyM) return _did(() => _push('/layers'));
    if (k == LogicalKeyboardKey.keyD) return _did(() => _push('/directions'));
    return false;
  }

  bool _did(VoidCallback what) {
    what();
    return true;
  }

  void _dropped(DropDoneDetails d) {
    for (final f in d.files.take(12)) {
      Log.say('drop', 'a file');
      Opened.give(Opened(path: f.path, name: f.name, type: f.mimeType ?? ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = ref.watch(tabsProvider), child = widget.child;
    final none = tabs.all.isEmpty || !MapPage.atSide(MediaQuery.sizeOf(context));
    final page = none || widget.at.startsWith('/guide') || widget.at == '/car'
        ? child
        : Stack(
            children: [
              Positioned.fill(child: child),
              _Strip(tabs: tabs),
            ],
          );
    if (!isDesk) return page;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (d) {
        setState(() => _over = false);
        _dropped(d);
      },
      child: Stack(
        children: [
          Positioned.fill(child: page),
          if (_over) const Positioned.fill(child: IgnorePointer(child: DropHere())),
        ],
      ),
    );
  }
}

/// Lies over everything while a file is held over the window.
class DropHere extends StatelessWidget {
  const DropHere({super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return ColoredBox(
      color: p.bg.withValues(alpha: 0.7),
      child: Center(
        child: YfCard(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              Icon(Ph.downloadSimple, size: 40, color: p.ink),
              Text(w('Let it go here'), style: YfType.heading.copyWith(color: p.ink)),
              Text(w('Ways, places, photos, or a list of addresses'), style: YfType.body.copyWith(color: p.inkSoft)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The maps that are open, at the top beside the panel.
class _Strip extends ConsumerWidget {
  const _Strip({required this.tabs});
  final MapTabs tabs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, safe = MediaQuery.paddingOf(context), t = ref.read(tabsProvider.notifier);
    return ValueListenableBuilder(
      valueListenable: Covered.now,
      builder: (context, c, _) => Positioned(
        left: c.left + 12,
        right: 72 + safe.right,
        top: c.top + safe.top + 12,
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final (i, x) in tabs.all.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Material(
                  color: i == tabs.now ? p.accent : p.surface,
                  borderRadius: BorderRadius.circular(YfRadii.pill),
                  child: Row(
                    children: [
                      YfPress(
                        onTap: () => i == tabs.now ? _rename(context, ref, i, x.name) : t.open(i),
                        radius: YfRadii.pill,
                        label: x.name,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 4, 0),
                          child: SizedBox(
                            height: 40,
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                x.name,
                                style: YfType.strong.copyWith(color: i == tabs.now ? p.onAccent : p.ink),
                              ),
                            ),
                          ),
                        ),
                      ),
                      YfPress(
                        onTap: () => t.close(i),
                        radius: YfRadii.pill,
                        label: w('Close {name}', {'name': x.name}),
                        child: SizedBox.square(
                          dimension: 36,
                          child: Icon(Ph.x, size: 14, color: i == tabs.now ? p.onAccent : p.inkSoft),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Material(
              color: p.surface,
              shape: const CircleBorder(),
              child: YfPress(
                onTap: t.add,
                radius: YfRadii.pill,
                label: w('One more map'),
                child: SizedBox.square(dimension: 40, child: Icon(Ph.plus, size: 18, color: p.ink)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, int i, String name) async {
    final text = TextEditingController(text: name), tabs = ref.read(tabsProvider.notifier);
    await showYfSheet<void>(
      context,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(w('Name of this map'), style: YfType.heading.copyWith(color: context.yf.ink)),
          YfField(controller: text, hint: name, autofocus: true, onSubmitted: (_) => Navigator.of(context).pop()),
          YfPrimaryButton(label: w('Done'), onTap: () => Navigator.of(context).pop()),
        ],
      ),
    );
    tabs.name(i, text.text);
    text.dispose();
  }
}
