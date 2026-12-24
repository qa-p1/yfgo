import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/world/regions.dart';

import 'app.dart';

void main() {
  testWidgets('the app opens on a phone with the region', (tester) async {
    final box = await pumpApp(tester);
    expect(find.text('Where to?'), findsOneWidget);
    expect(find.text('Food'), findsOneWidget);
    expect(find.bySemanticsLabel('Saved'), findsOneWidget);
    expect(box.read(regionsProvider).single.name, 'Connaught Place');
  });

  testWidgets('it opens in a wide window with the rail', (tester) async {
    await pumpApp(tester, size: const Size(1280, 820));
    expect(find.text('Where to?'), findsOneWidget);
    expect(find.bySemanticsLabel('Offline maps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it opens on the smallest phone with the largest words', (tester) async {
    await pumpApp(tester, size: const Size(320, 480), words: 1.6);
    expect(tester.takeException(), isNull);
  });
}
