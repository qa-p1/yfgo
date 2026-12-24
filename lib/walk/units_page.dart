import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/steps.dart';
import '../core/words/words.dart';

/// Walks in minutes, in steps or in songs.
class UnitsPage extends ConsumerWidget {
  const UnitsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.yf, s = ref.read(settingsProvider.notifier), foot = ref.watch(onFootProvider);
    final m = ref.watch(amountsProvider), from = ref.watch(setting(stepFromSetting));
    final step = m.miles ? '${m.number(foot.step / 0.3048, 1)} ${w('ft')}' : '${(foot.step * 100).round()} cm';
    return MapPage(
      head: PageTop(w('How far is a walk?')),
      children: [
        YfCard.rows([
          for (final (id, icon, title) in [
            ('time', Ph.clock, w('Minutes and metres')),
            ('steps', Ph.footprints, w('Steps')),
            ('songs', Ph.musicNotes, w('Songs')),
          ])
            () {
              final f = OnFoot(how: id, step: foot.step, amounts: m);
              return YfRow(
                icon: icon,
                title: title,
                detail: w('A walk of 20 minutes: {how}', {
                  'how': id == 'time' ? '${f.long(1500, 1200)}, ${m.way(1500)}' : f.long(1500, 1200),
                }),
                trailing: foot.how == id ? Icon(Ph.check, color: p.accentText, size: 20) : const SizedBox.shrink(),
                onTap: () => s.put(onFootSetting, id),
              );
            }(),
        ]),
        if (foot.how == 'songs')
          Text(w('A song has three and a half minutes.'), style: YfType.body.copyWith(color: p.inkSoft)),
        if (foot.how == 'steps')
          YfCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Text(w('Your step has {way}', {'way': step}), style: YfType.strong.copyWith(color: p.ink)),
                Semantics(
                  label: w('Length of your step'),
                  child: Slider(
                    value: foot.step.clamp(0.45, 1.05),
                    min: 0.45,
                    max: 1.05,
                    divisions: 60,
                    onChanged: (x) => s.put(stepSetting, x),
                  ),
                ),
                Text(
                  from > 0
                      ? w('Learnt from {way} of your walks, and it goes on learning.', {'way': m.way(from)})
                      : w('A guess. When you walk with the guidance of yfgo, the phone counts and learns it.'),
                  style: YfType.caption.copyWith(color: p.inkSoft),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
