import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

/// A chip that does something at once.
class MapChip extends StatelessWidget {
  const MapChip({super.key, this.icon, required this.label, required this.onTap, this.on = false, this.raised = false});
  final IconData? icon;
  final String label;
  final VoidCallback onTap;
  final bool on;

  /// Set inside a card or a sheet, so it is seen there.
  final bool raised;
  @override
  Widget build(BuildContext context) {
    final p = context.yf, ink = on ? p.onAccent : p.ink;
    return YfPress(
      onTap: onTap,
      radius: YfRadii.chip,
      selected: on ? true : null,
      color: on ? p.accent : (raised ? p.raised : p.surface),
      child: SizedBox(
        height: YfSize.minTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (icon != null) Icon(icon, size: 18, color: ink),
              Flexible(
                child: Text(
                  label,
                  style: YfType.strong.copyWith(color: ink, fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
