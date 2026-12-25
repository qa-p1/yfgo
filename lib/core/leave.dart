import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:yf_kit/yf_kit.dart';

import 'errors.dart';

/// Closes the page or the sheet that [context] stands in, and never another one. A second tap, or a tap while it is closing
/// already, does nothing. Where nothing lies under a page, the map comes.
void leave(BuildContext context, [Object? result]) {
  if (context.mounted) leaver(context)(result);
}

/// The same for after a wait: it is taken before, because the page may be gone by then.
void Function([Object? result]) leaver(BuildContext context) {
  final route = ModalRoute.of(context), nav = Navigator.of(context), router = GoRouter.maybeOf(context);
  return ([result]) {
    if (!nav.mounted || route == null || !route.isCurrent) return;
    nav.canPop() ? nav.pop(result) : router?.go('/');
  };
}

/// For pages that keep something: a second tap while the first one is still at work would keep it twice.
mixin Once<T extends StatefulWidget> on State<T> {
  bool _runs = false;

  /// Runs [work] unless it runs already. When it fails, that is said and the page stays.
  Future<void> once(Future<void> Function() work) async {
    if (_runs) return;
    _runs = true;
    try {
      await work();
    } on Object catch (x) {
      final e = AppFailure.of(x);
      if (mounted && !e.stopped) showYfToast(context, e.say);
    } finally {
      _runs = false;
    }
  }
}
