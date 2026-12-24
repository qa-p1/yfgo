import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import '../core/point.dart';
import '../core/ui/code_view.dart';
import '../core/words/words.dart';
import 'tickets.dart';

/// The ticket for a gate, ready to be read by it. Without one it offers to add it.
class TicketNow extends ConsumerWidget {
  const TicketNow({super.key, required this.station, this.at, this.large = false});
  final String station;
  final Point? at;

  /// At the gate: the code itself is shown.
  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ticketFor(ref.watch(ticketsProvider).value ?? const [], at: at, station: station);
    if (t == null) {
      return YfCard(
        child: YfRow(
          icon: Ph.ticket,
          title: w('Add your ticket'),
          detail: w('It comes up by itself when you are at the gate'),
          onTap: () => context.push('/tickets/add', extra: (station, at)),
        ),
      );
    }
    return YfCard(
      child: Column(
        spacing: 12,
        children: [
          YfRow(
            icon: Ph.ticket,
            title: t.name,
            detail: large ? w('Hold it to the gate') : w('Your ticket'),
            onTap: () => context.push('/tickets/show', extra: t),
          ),
          if (large) TicketFace(t, size: 200),
        ],
      ),
    );
  }
}

/// The code of a ticket, or its picture.
class TicketFace extends StatelessWidget {
  const TicketFace(this.ticket, {super.key, this.size = 260});
  final Ticket ticket;
  final double size;
  @override
  Widget build(BuildContext context) {
    final f = ticket.picture;
    if (ticket.code.isNotEmpty) return CodeView(ticket.code, size: size);
    if (f == null || !f.existsSync()) {
      return Text(w('The picture is not on this device.'), style: YfType.body.copyWith(color: context.yf.inkSoft));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(YfRadii.chip),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size * 1.6),
        child: Image.file(f, fit: BoxFit.contain, semanticLabel: ticket.name),
      ),
    );
  }
}
