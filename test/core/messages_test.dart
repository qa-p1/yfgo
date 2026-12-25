import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/words/words.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../net.dart';

void main() {
  testWidgets('a message with a button goes by itself', (t) async {
    await pumpApp(t, route: '/tools', overrides: [FakeNet().override]);
    showYfToast(t.element(find.byType(EditableText).first), w('Saved.'), action: w('Undo'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Undo'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Undo'), findsNothing);
  });
}
