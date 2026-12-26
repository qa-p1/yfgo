import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/map/on_map.dart';

class _Page extends ConsumerStatefulWidget {
  const _Page({super.key});
  @override
  ConsumerState<_Page> createState() => _PageState();
}

class _PageState extends ConsumerState<_Page> with OnMap {
  final went = <String>[];

  @override
  void initState() {
    super.initState();
    aim(() => went.add('early')); // the answer was here before the page was
  }

  @override
  void drawOnMap() {}

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('a move of the map that comes too early, or under another page, is made as soon as the page is on top', (
    t,
  ) async {
    final page = GlobalKey<_PageState>(), nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: nav,
          home: _Page(key: page),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(page.currentState!.went, ['early']);

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Page()));
    await t.pumpAndSettle();
    page.currentState!
      ..aim(() => page.currentState!.went.add('old'))
      ..aim(() => page.currentState!.went.add('new'));
    expect(page.currentState!.went, ['early']);
    nav.currentState!.pop();
    await t.pumpAndSettle();
    expect(page.currentState!.went, ['early', 'new']);
  });
}
