import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

/// Reads a number as people write it, with a comma or a dot. Null when it is none.
double? readNumber(String s) {
  final t = s.trim().replaceAll(' ', '').replaceAll(',', '.');
  final v = double.tryParse(t);
  return v == null || v.isNaN || v.isInfinite || v < 0 ? null : v;
}

/// `7.5`, and nothing for 0: not known.
String writeNumber(double v) {
  if (v == 0) return '';
  final s = v.toStringAsFixed(3);
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// A number with its name before it and its unit behind it. Empty means not known and gives 0.
class NumberRow extends StatefulWidget {
  const NumberRow({
    super.key,
    required this.label,
    required this.value,
    required this.unit,
    required this.onChanged,
    this.hint,
  });
  final String label, unit;
  final double value;
  final ValueChanged<double> onChanged;

  /// Seen while it is empty.
  final String? hint;

  @override
  State<NumberRow> createState() => _NumberRowState();
}

class _NumberRowState extends State<NumberRow> {
  late final _text = TextEditingController(text: writeNumber(widget.value));

  @override
  void didUpdateWidget(NumberRow old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && (readNumber(_text.text) ?? 0) != widget.value)
      _text.text = writeNumber(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        spacing: 10,
        children: [
          Expanded(
            child: ExcludeSemantics(
              child: Text(widget.label, style: YfType.strong.copyWith(color: p.ink)),
            ),
          ),
          SizedBox(
            width: 96,
            child: Semantics(
              label: '${widget.label}, ${widget.unit}',
              child: TextField(
                controller: _text,
                textAlign: TextAlign.end,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
                  LengthLimitingTextInputFormatter(9),
                ],
                style: YfType.strong.copyWith(color: p.ink),
                cursorColor: p.accent,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintStyle: YfType.body.copyWith(color: p.inkFaint),
                  filled: true,
                  fillColor: p.raised,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(YfRadii.quiet),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (s) => widget.onChanged(readNumber(s) ?? 0),
              ),
            ),
          ),
          SizedBox(
            width: 52,
            child: ExcludeSemantics(
              child: Text(widget.unit, style: YfType.caption.copyWith(color: p.inkSoft)),
            ),
          ),
        ],
      ),
    );
  }
}
