import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/leave.dart';
import '../core/sheet/map_page.dart';
import '../core/sheet/map_sheet.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/geo.dart';
import '../map/hands.dart';
import '../map/yf_map.dart';
import '../world/address.dart';
import '../world/area_online.dart';

/// The person moves the map under a pin, and takes what is there.
class PickMapPage extends ConsumerStatefulWidget {
  const PickMapPage({super.key, required this.title});
  final String title;
  @override
  ConsumerState<PickMapPage> createState() => _PickMapPageState();
}

class _PickMapPageState extends ConsumerState<PickMapPage> {
  late final MapHands _hands = ref.read(mapProvider);
  Timer? _wait;
  YfAddress? _at;
  Point? _for;

  @override
  void initState() {
    super.initState();
    _hands.cam.addListener(_moved);
    _moved();
  }

  @override
  void dispose() {
    _hands.cam.removeListener(_moved);
    _wait?.cancel();
    super.dispose();
  }

  void _moved() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 180), () async {
      final p = _hands.middle;
      final a = await addressAt(ref.read(areaOnlineProvider), p).onError((_, _) => null);
      if (mounted && p == _hands.middle) {
        setState(() {
          _at = a;
          _for = p;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = _at, line = a?.line ?? '';
    return MapPage(
      rest: SheetRest.low,
      onMap: IgnorePointer(
        child: Center(
          child: Transform.translate(
            offset: const Offset(0, -20),
            child: Icon(
              PhFill.mapPin,
              size: 46,
              color: context.yf.accent,
              semanticLabel: w('The point that you choose'),
            ),
          ),
        ),
      ),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          PageTop(widget.title),
          Text(
            line.isEmpty ? w('Move the map under the pin.') : line,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: YfType.body.copyWith(color: context.yf.inkSoft),
          ),
          YfPrimaryButton(
            label: w('Take this place'),
            icon: Ph.check,
            onTap: () {
              final p = _for ?? _hands.middle;
              final street = [a?.street ?? '', a?.house ?? ''].where((s) => s.isNotEmpty).join(' ');
              leave(context, Spot(at: p, street: street, area: a?.area ?? '', source: 'you'));
            },
          ),
        ],
      ),
    );
  }
}
