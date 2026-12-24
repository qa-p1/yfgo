import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

/// What the sheet is on a wide window or sideways: a panel of 390 px beside the map.
class SidePanel extends StatelessWidget {
  const SidePanel({super.key, required this.head, required this.children, this.bottomGap = 0});
  final Widget head;
  final List<Widget> children;
  final double bottomGap;

  static const width = 390.0;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return Material(
      color: context.yf.bg,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.only(top: safe.top + 16),
            child: head,
          ),
          Expanded(
            child: Listener(
              onPointerMove: (m) => m.delta.dy.abs() > 2 ? FocusManager.instance.primaryFocus?.unfocus() : null,
              child: ListView(
                padding: EdgeInsets.only(
                  bottom: 24 + bottomGap + safe.bottom + MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
