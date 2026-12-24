import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'tokens.dart';
import 'type.dart';

/// A line of text to type in, with an icon before it and an action after it.
class YfField extends StatelessWidget {
  const YfField({
    super.key,
    this.controller,
    this.focusNode,
    required this.hint,
    this.icon,
    this.trailing,
    this.onChanged,
    this.onSubmitted,
    this.onPage = false,
    this.lines = 1,
    this.keyboard,
    this.autofocus = false,
    this.obscure = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final IconData? icon;

  /// A button at the end: Paste, Clear.
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Set when the field sits on the page itself and not inside a card.
  final bool onPage;
  final int lines;
  final TextInputType? keyboard;
  final bool autofocus;
  final bool obscure;

  @override
  Widget build(BuildContext context) {
    final p = context.yf;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      autofocus: autofocus,
      obscureText: obscure,
      minLines: lines,
      maxLines: lines,
      keyboardType: keyboard ?? (lines > 1 ? TextInputType.multiline : null),
      style: YfType.body.copyWith(color: p.ink),
      decoration: InputDecoration(
        hintText: hint,
        fillColor: onPage ? p.surface : p.raised,
        constraints: const BoxConstraints(minHeight: YfSize.primary),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        prefixIcon: icon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 18, right: 12),
                child: Icon(icon, size: 21, color: p.inkSoft),
              ),
        prefixIconConstraints: const BoxConstraints(minHeight: YfSize.minTap),
        suffixIcon: trailing == null
            ? null
            : Padding(padding: const EdgeInsets.all(7), child: trailing),
        suffixIconConstraints: const BoxConstraints(minHeight: YfSize.minTap),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YfRadii.primary),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YfRadii.primary),
          borderSide: BorderSide(color: p.accent, width: 2),
        ),
      ),
    );
  }
}
