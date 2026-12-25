import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../leave.dart';
import '../spot.dart';

/// For a page that needs a place first: lets the person choose one, then shows the page. Going back from the choice goes back
/// altogether.
class PickFirst extends StatefulWidget {
  const PickFirst({super.key, required this.title, required this.then});
  final String title;
  final Widget Function(Spot s) then;
  @override
  State<PickFirst> createState() => _PickFirstState();
}

class _PickFirstState extends State<PickFirst> {
  Spot? _spot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final s = await context.push<Spot>('/pick?title=${Uri.encodeQueryComponent(widget.title)}');
      if (!mounted) return;
      s == null ? leave(context) : setState(() => _spot = s);
    });
  }

  @override
  Widget build(BuildContext context) => _spot == null ? const SizedBox.shrink() : widget.then(_spot!);
}
