import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// Where a thing is found besides search.
enum EntryKind { tool, page, setting }

/// A page, a tool or a setting that a person can find by name: in search, in "All tools", in "Everything it does" and with
/// Ctrl K. Each folder lists its own in its `routes.dart`.
class Entry {
  const Entry(
    this.title,
    this.icon,
    this.route, {
    this.words = '',
    this.kind = EntryKind.tool,
    this.features = const [],
    this.order = 100,
  });

  /// English: shown through `w()`.
  final String title;
  final IconData icon;

  /// Where it goes, for `context.push`.
  final String route;

  /// Other words people use for it, English and everyday ones, with spaces between.
  final String words;
  final EntryKind kind;

  /// Numbers of `docs/features.md` that it shows.
  final List<String> features;
  final int order;
}

/// What a folder of the app brings along.
class PartOfApp {
  const PartOfApp({this.routes = const [], this.entries = const [], this.start, this.over = const []});
  final List<RouteBase> routes;
  final List<Entry> entries;

  /// Runs once after the first frame: listeners that live as long as the app.
  final void Function(WidgetRef ref)? start;

  /// Lies over the map on the start page, such as the weather.
  final List<Widget> over;
}

/// All of them, given by `lib/parts.dart`.
final partsProvider = Provider<List<PartOfApp>>((ref) => const []);
final entriesProvider = Provider<List<Entry>>(
  (ref) => [for (final p in ref.watch(partsProvider)) ...p.entries]..sort((a, b) => a.order.compareTo(b.order)),
);

/// Whether some folder of the app has this page, so a button that leads there is shown only when it is.
bool hasPage(WidgetRef ref, String route) => hasPageOf(ref.read(partsProvider), route);

bool hasPageOf(List<PartOfApp> parts, String route) {
  final path = route.split('?').first;
  bool any(List<RouteBase> l, String before) => l.any((r) {
    if (r is! GoRoute) return any(r.routes, before);
    final own = r.path.startsWith('/') ? r.path : '$before/${r.path}';
    final want = path.split('/'), have = own.split('/');
    final fits =
        want.length == have.length &&
        [for (var i = 0; i < want.length; i++) have[i].startsWith(':') || have[i] == want[i]].every((x) => x);
    return fits || any(r.routes, own);
  });
  return parts.any((p) => any(p.routes, ''));
}
