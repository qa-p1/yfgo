import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

/// A slider with its name on the left and what it says on the right.
class Slide extends StatelessWidget {
  const Slide({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.say,
    required this.onChanged,
    this.onDone,
  });
  final String label;
  final double value, min, max;
  final String Function(double) say;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onDone;

  @override
  Widget build(BuildContext context) {
    final p = context.yf, v = value.clamp(min, max).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: YfType.body.copyWith(color: p.inkSoft)),
            ),
            Text(say(v), style: YfType.strong.copyWith(color: p.ink)),
          ],
        ),
        Semantics(
          label: label,
          child: Slider(
            value: v,
            min: min,
            max: max,
            semanticFormatterCallback: say,
            onChanged: onChanged,
            onChangeEnd: onDone,
          ),
        ),
      ],
    );
  }
}
