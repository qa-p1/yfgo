import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// A route whose page lies over the map: what is free of the page is the map, and touches go through to it.
GoRoute yfRoute(
  String path,
  Widget Function(BuildContext context, GoRouterState state) page, {
  List<RouteBase> routes = const [],
}) => GoRoute(
  path: path,
  pageBuilder: (context, state) =>
      MapRoutePage<void>(key: state.pageKey, name: state.uri.path, child: page(context, state)),
  routes: routes,
);

/// What a page was given. After the system closed the app and brought it back, or from a link, there is nothing: then null.
extension Given on GoRouterState {
  T? given<T extends Object>() => switch (extra) {
    final T x => x,
    _ => null,
  };
}

class MapRoutePage<T> extends Page<T> {
  const MapRoutePage({super.key, super.name, super.arguments, required this.child});
  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => _MapRoute<T>(this);
}

class _MapRoute<T> extends PageRoute<T> {
  _MapRoute(MapRoutePage<T> page) : super(settings: page);

  MapRoutePage<T> get _page => settings as MapRoutePage<T>;

  // The page before is not drawn, but keeps its words, its list and its sheet.
  @override
  bool get opaque => true;
  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  /// Nothing between the page and the map: the map takes the touches that the page leaves.
  @override
  Widget buildModalBarrier() => const IgnorePointer(child: SizedBox.expand());

  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> b) =>
      Semantics(scopesRoute: true, explicitChildNodes: true, child: _page.child);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> a, Animation<double> b, Widget child) => child;
}
