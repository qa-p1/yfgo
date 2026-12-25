import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/leave.dart';
import '../core/ui/chip.dart';
import '../core/words/words.dart';
import '../map/icons.g.dart';

/// Filters in the order in which people need them. The core has all of them as flags of a place.
const filterFlags = [
  'vegetarian',
  'vegan',
  'jain',
  'halal',
  'kosher',
  'wheelchair',
  'outdoor',
  'wifi',
  'card',
  'cash',
  'quiet',
  'free',
  'dogs',
  'ac',
  'takeaway',
  'delivery',
  'always',
  'baby',
  'women',
  'breakfast',
];

String flagTitle(String id) => switch (id) {
  'vegetarian' => w('Vegetarian'),
  'vegan' => w('Vegan'),
  'halal' => w('Halal'),
  'jain' => w('Jain'),
  'kosher' => w('Kosher'),
  'wheelchair' => w('Step free'),
  'outdoor' => w('Outdoor seats'),
  'wifi' => w('Wi-Fi'),
  'cash' => w('Takes cash'),
  'card' => w('Takes cards'),
  'dogs' => w('Dogs welcome'),
  'quiet' => w('Quiet'),
  'free' => w('Free'),
  'always' => w('Open day and night'),
  'takeaway' => w('Takeaway'),
  'delivery' => w('Delivery'),
  'ac' => w('Cool inside'),
  'covered' => w('With a roof'),
  'lit' => w('Lit at night'),
  'shower' => w('Showers'),
  'baby' => w('Baby changing'),
  'women' => w('For women'),
  'smoking' => w('Smoking area'),
  'alcohol' => w('Serves alcohol'),
  'breakfast' => w('Breakfast'),
  _ => id,
};

/// "Only show": each tap searches again under the sheet.
Future<void> showFilters(BuildContext context, YfFilter now, void Function(List<String> flags, bool open) onChanged) {
  final flags = {...now.flags};
  var open = now.open;
  return showYfSheet<void>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, set) {
        void change(void Function() f) {
          set(f);
          onChanged(flags.toList(), open);
        }

        final icons = {for (final f in yfFlags()) f.id: iconsByName[f.icon]};
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            Text(w('Only show'), style: YfType.heading.copyWith(color: context.yf.ink)),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _chip(context, w('Open now'), Ph.clock, open, () => change(() => open = !open)),
                for (final f in filterFlags)
                  _chip(
                    context,
                    flagTitle(f),
                    icons[f],
                    flags.contains(f),
                    () => change(() => flags.contains(f) ? flags.remove(f) : flags.add(f)),
                  ),
              ],
            ),
            Text(
              w('Places that do not say so in the map are left out, because it is not known.'),
              style: YfType.caption.copyWith(color: context.yf.inkSoft),
            ),
            YfPrimaryButton(label: w('Done'), onTap: () => leave(context)),
          ],
        );
      },
    ),
  );
}

Widget _chip(BuildContext context, String label, IconData? icon, bool on, VoidCallback onTap) =>
    MapChip(icon: icon, label: label, on: on, onTap: onTap, raised: true);
