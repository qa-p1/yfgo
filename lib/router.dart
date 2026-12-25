import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app_shell.dart';
import 'core/entries.dart';
import 'core/page.dart';
import 'core/tried.dart';
import 'home_page.dart';

/// Pages lie over the one map. `/` is the map itself, `/around`, `/saved`, `/trips` and `/you` are the other places of the
/// bottom bar, and everything else is pushed on top of them.
final routerProvider = Provider<GoRouter>((ref) {
  final parts = ref.watch(partsProvider);
  final router = GoRouter(
    initialLocation: Platform.environment['YFGO_ROUTE'] ?? '/', // for pictures and tests
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(at: state.uri.path, child: child),
        routes: [yfRoute('/', (context, state) => const HomePage()), for (final p in parts) ...p.routes],
      ),
    ],
    errorPageBuilder: (context, state) => MapRoutePage<void>(key: state.pageKey, child: const HomePage()),
  );
  void went() {
    // Not while the pages are being built.
    scheduleMicrotask(() {
      if (ref.mounted) pageOpened(ref, router.state.uri.path);
    });
  }

  router.routerDelegate.addListener(went);
  ref.onDispose(() => router.routerDelegate.removeListener(went));
  return router;
});

/// The five places of the bottom bar.
const roots = ['/', '/around', '/saved', '/trips', '/you'];

void goRoot(BuildContext context, int i) => context.go(roots[i]);

/// Opens a page from the bar or the rail: it is pushed once and not a second time.
void openEntry(BuildContext context, String route) {
  if (GoRouterState.of(context).uri.path != route) context.push(route);
}
