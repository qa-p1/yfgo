import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/settings.dart';
import '../core/sheet/map_page.dart';
import '../core/words/words.dart';
import '../search/search.dart';
import '../world/ways.dart';

/// Everything for cyclists: how they ride, and what helps on the way.
class BikePage extends ConsumerWidget {
  const BikePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kind = ref.watch(setting(bikeSetting)), p = context.yf;
    return MapPage(
      head: PageTop(w('Cycling')),
      children: [
        YfSection(w('How do you ride?')),
        YfCard.rows([
          for (final r in riders)
            YfRow(
              icon: r.icon,
              title: r.name,
              detail: r.about,
              trailing: kind == r.id ? Icon(Ph.check, color: p.accentText, size: 20) : const SizedBox.shrink(),
              onTap: () => ref.read(settingsProvider.notifier).put(bikeSetting, r.id),
            ),
        ]),
        YfSection(w('On the way')),
        YfCard.rows([
          YfRow(icon: Ph.wrench, title: w('Repair, air and shops'), onTap: () => Search.near(context, 'bicycle')),
          YfRow(icon: Ph.drop, title: w('Drinking water'), onTap: () => Search.near(context, 'water')),
          YfRow(
            icon: Ph.letterCircleP,
            title: w('Where to lock it'),
            onTap: () => Search.near(context, 'bicycle_parking'),
          ),
          YfRow(icon: Ph.bicycle, title: w('Shared bikes'), onTap: () => context.push('/bikes')),
          YfRow(
            icon: Ph.arrowsClockwise,
            title: w('Round trip by bike'),
            onTap: () => context.push('/walk/round?by=bike'),
          ),
          YfRow(icon: Ph.record, title: w('Record a ride'), onTap: () => context.push('/record')),
          YfRow(icon: Ph.heartbeat, title: w('Heart rate and power'), onTap: () => context.push('/sensors')),
        ]),
      ],
    );
  }
}
