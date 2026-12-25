import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/quiet.dart';
import '../core/settings.dart';
import '../core/words/words.dart';

/// On the start page while no traces are kept, so that nobody wonders where the last searches are.
class QuietRuns extends ConsumerWidget {
  const QuietRuns({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => !ref.watch(setting(leaveNoTrace))
      ? const SizedBox.shrink()
      : YfCard.rows([
          YfRow(
            icon: Ph.maskHappy,
            title: w('Leaving no trace'),
            detail: w('Nothing you look for or visit is written down'),
            trailing: YfIconButton(
              icon: Ph.x,
              label: w('Write down again'),
              onTap: () => ref.read(settingsProvider.notifier).put(leaveNoTrace, false),
            ),
          ),
        ]);
}
