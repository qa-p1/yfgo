import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/point.dart';
import '../core/words/words.dart';
import '../map/chrome.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import 'finder.dart';

/// "Search this area", after a finger moved the map by more than a third of the screen. Nothing searches again by itself.
class SearchHere extends ConsumerStatefulWidget {
  const SearchHere({super.key, required this.finder, this.onSearch});
  final Finder finder;
  final VoidCallback? onSearch;
  @override
  ConsumerState<SearchHere> createState() => _SearchHereState();
}

class _SearchHereState extends ConsumerState<SearchHere> {
  late final MapHands _hands = ref.read(mapProvider);
  Cam? _start;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _hands.cam.addListener(_moved);
  }

  @override
  void dispose() {
    _hands.cam.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    final now = _hands.cam.value;
    if (now == null) return;
    if (!_hands.byHand.value) {
      // The app moved the map itself, to show what was found.
      if (!_shown) _start = now;
      return;
    }
    final from = _start ??= now;
    final wide = 360 / math.pow(2, now.zoom) * MediaQuery.sizeOf(context).width / 512;
    final dx = (now.at.$1 - from.at.$1).abs(), dy = metresBetween((from.at.$1, now.at.$2), from.at) / 111320;
    final far = dx > wide / 3 || dy > wide / 3 || (now.zoom - from.zoom).abs() > 1.2;
    if (far != _shown) setState(() => _shown = far);
  }

  @override
  Widget build(BuildContext context) => !_shown
      ? const SizedBox.shrink()
      : SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FloatingCard(
                child: YfPress(
                  color: context.yf.surface,
                  radius: 17,
                  onTap: () {
                    _start = _hands.cam.value;
                    setState(() => _shown = false);
                    widget.onSearch?.call();
                    widget.finder.searchHere();
                  },
                  child: SizedBox(
                    height: 46,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Icon(Ph.arrowClockwise, size: 18, color: context.yf.accentText),
                          Text(w('Search this area'), style: YfType.strong.copyWith(color: context.yf.ink)),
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
