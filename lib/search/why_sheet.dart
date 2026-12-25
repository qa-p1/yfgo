import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/search.dart';
import '../core/leave.dart';
import '../core/settings.dart';
import '../core/spot.dart';
import '../core/words/words.dart';
import '../core/yours.dart';
import '../map/ui/place_row.dart';
import 'finder.dart';

/// "Why this?": one line, the five parts of the score, and the switch for learning.
void showWhy(BuildContext context, WidgetRef ref, YfHit h, String typed) => showYfSheet<void>(
  context,
  builder: (context) => Consumer(
    builder: (context, ref, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(
          w('Why {place}?', {'place': Spot.of(h.place).title}),
          style: YfType.heading.copyWith(color: context.yf.ink),
        ),
        Text(whyWords(h, typed), style: YfType.body.copyWith(color: context.yf.ink)),
        for (final (title, v) in [
          (w('Its words'), h.why.words),
          (w('How near'), h.why.near),
          (w('How known'), h.why.known),
          (w('Yours'), h.why.you),
          (w('The hour'), h.why.now),
        ])
          MergeSemantics(
            child: Row(
              spacing: 12,
              children: [
                SizedBox(
                  width: 104,
                  child: Text(title, style: YfType.caption.copyWith(color: context.yf.inkSoft)),
                ),
                Expanded(
                  child: Semantics(
                    value: '${(v * 100).round()}%',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: v.clamp(0, 1).toDouble(),
                        minHeight: 8,
                        color: context.yf.accent,
                        backgroundColor: context.yf.raised,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        YfSwitchRow(
          icon: Ph.brain,
          title: w('Learn from what I open'),
          detail: w('Only on this device'),
          value: ref.watch(setting(learnSetting)),
          onChanged: (v) => ref.read(settingsProvider.notifier).put(learnSetting, v),
        ),
        PlainRow(
          lead: const YfBadge(Ph.trash),
          title: PlainRow.titleText(context, w('Forget what search learnt')),
          under: PlainRow.underText(context, w('Your last searches and opened places')),
          onTap: () {
            ref.read(recents).forgetAll();
            leave(context);
          },
        ),
      ],
    ),
  ),
);
