import 'package:flutter/widgets.dart';
import 'package:yf_kit/yf_kit.dart';

/// Like [YfPill], for words of any length: what does not fit goes on in the next line.
class FactPill extends StatelessWidget {
  const FactPill(this.label, {super.key, this.icon, this.accent = false});
  final String label;
  final IconData? icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final p = context.yf, ink = accent ? p.accentText : p.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: accent ? p.accentSoft : p.raised,
        borderRadius: BorderRadius.circular(YfRadii.badge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          if (icon != null) Icon(icon, size: 14, color: ink),
          Flexible(
            child: Text(label, style: YfType.small.copyWith(color: ink)),
          ),
        ],
      ),
    );
  }
}
