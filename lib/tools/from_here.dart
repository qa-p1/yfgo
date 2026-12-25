import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/location.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../map/yf_map.dart';
import '../search/search.dart';

/// Where a tool begins: the place it was given, else you, else the middle of the map.
Spot startOf(WidgetRef ref, Spot? given) {
  if (given != null) return given;
  final me = ref.read(meProvider);
  return me.at != null && me.no == NoHere.none
      ? Spot(at: me.at!, name: w('Where I am'), source: 'you')
      : Spot(at: ref.read(mapProvider).middle, name: w('The middle of the map'), source: 'you');
}

/// The row that says from where, and changes it.
class FromRow extends StatelessWidget {
  const FromRow({super.key, required this.spot, required this.onChanged, this.title});
  final Spot spot;
  final void Function(Spot s) onChanged;
  final String? title;

  @override
  Widget build(BuildContext context) => YfCard.rows([
    YfRow(
      icon: Ph.mapPin,
      title: spot.title,
      detail: title ?? w('From here. Tap to change it.'),
      trailing: Icon(Ph.pencilSimple, size: 18, color: context.yf.inkSoft),
      onTap: () async {
        final s = await Search.pick(context, title: w('From where?'));
        if (s != null) onChanged(s);
      },
    ),
  ]);
}
