import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/garage.dart';
import '../core/words/words.dart';
import '../world/ways.dart';

/// For an electric car whose battery is known: with how much it arrives, and stops to charge when that is not enough.
class ChargeCard extends ConsumerWidget {
  const ChargeCard({super.key, required this.way, required this.onPlan});
  final Way way;
  final VoidCallback onPlan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(vehicleProvider(way.about.by));
    if (!v.electric || v.holds <= 0) return const SizedBox.shrink();
    final needs = way.core.price(vehicle: v.core, prices: ref.watch(pricesProvider(v.fuel))).fuel;
    if (needs == null) return const SizedBox.shrink();
    final left = v.left - needs / v.holds, low = left < 0.15;
    return YfCard(
      child: YfRow(
        icon: low ? Ph.batteryLow : Ph.batteryHigh,
        title: left <= 0
            ? w('The charge does not last')
            : w('Arrive with about {n}% left', {'n': (left * 100).round()}),
        detail: low ? w('Plan stops to charge') : w('Now {n}%, {name}', {'n': (v.left * 100).round(), 'name': v.title}),
        onTap: low ? onPlan : null,
      ),
    );
  }
}
