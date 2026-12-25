import 'package:material_ui/material_ui.dart';

/// Shows the short messages at the bottom, as Flutter does, but each goes by itself: Flutter leaves one with a button, such as
/// "Saved. Undo", until somebody taps it away.
class Messages extends ScaffoldMessenger {
  const Messages({super.key, required super.child});
  @override
  ScaffoldMessengerState createState() => _MessagesState();
}

class _MessagesState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) => super.showSnackBar(
    SnackBar(
      key: snackBar.key,
      width: snackBar.width,
      margin: snackBar.margin,
      padding: snackBar.padding,
      behavior: snackBar.behavior,
      content: snackBar.content,
      action: snackBar.action,
      duration: snackBar.duration,
      persist: false,
    ),
    snackBarAnimationStyle: snackBarAnimationStyle,
  );
}
