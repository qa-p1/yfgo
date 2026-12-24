import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import '../core/words/words.dart';
import 'guide_service.dart';

/// On the start page while a guidance runs: the way back to it.
class GuideRuns extends ConsumerWidget {
  const GuideRuns({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(guideProvider), m = ref.watch(amountsProvider);
    if (v == null || v.arrived) return const SizedBox.shrink();
    return YfCard(
      child: YfRow(
        icon: PhFill.navigationArrow,
        title: w('On the way to {place}', {'place': v.going.to.title}),
        detail: w('There at {time}, {way} left', {'time': m.hour(v.arrive), 'way': m.way(v.left)}),
        trailing: YfIconButton(icon: Ph.x, label: w('Stop'), onTap: ref.read(guideProvider.notifier).stop),
        onTap: () => context.push('/guide'),
      ),
    );
  }
}
