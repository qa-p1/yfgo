import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/bridge/api/route.dart';
import '../core/link/sent.dart';
import '../core/words/words.dart';
import '../directions/directions.dart';

/// On the start page: what the computer sent to the phone, or the other way round.
class SentHere extends ConsumerWidget {
  const SentHere({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sentHere).firstOrNull;
    if (s == null) return const SizedBox.shrink();
    void open() {
      ref.read(sending).done(s);
      s.isTrip
          ? Directions.open(context, s.to, stops: s.stops, by: YfBy.values.asNameMap()[s.by])
          : context.push('/place', extra: s.to);
    }

    return YfCard.rows([
      YfRow(
        icon: s.isTrip ? Ph.path : Ph.mapPin,
        title: s.to.title,
        detail: w('From your other device'),
        onTap: open,
        trailing: YfIconButton(icon: Ph.x, label: w('Close'), onTap: () => ref.read(sending).done(s)),
      ),
    ]);
  }
}
