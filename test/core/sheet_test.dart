import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/sheet/covered.dart';
import 'package:yfgo/core/sheet/map_page.dart';
import 'package:yfgo/core/sheet/map_sheet.dart';
import 'package:yfgo/core/ui/colours.dart';

const bar = 64.0;

late MapSheetController sheet;

Future<void> open(
  WidgetTester t, {
  Size size = const Size(390, 844),
  double text = 1,
  int rows = 40,
  double head = 110,
  double keyboard = 0,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: text,
        maxScaleFactor: text,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              const ColoredBox(color: Colors.green, child: SizedBox.expand()),
              MapSheet(
                controller: sheet,
                bottomBar: bar,
                head: SizedBox(
                  key: const Key('head'),
                  height: head * text,
                  child: const TextField(key: Key('field')),
                ),
                children: [for (var i = 0; i < rows; i++) SizedBox(height: 56, child: Text('row $i'))],
              ),
              const Align(
                alignment: Alignment.bottomCenter,
                child: ColoredBox(
                  key: Key('bar'),
                  color: Colors.white,
                  child: SizedBox(height: bar, width: double.infinity),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

double listAt(WidgetTester t) => t
    .state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)))
    .position
    .pixels;

/// What must be true whenever nothing moves.
void whole(WidgetTester t, [String why = '']) {
  final screen = t.view.physicalSize.height;
  final head = t.getRect(find.byKey(const Key('head')));
  expect(head.top, greaterThanOrEqualTo(0), reason: 'the head left the screen at the top $why');
  expect(head.bottom, lessThanOrEqualTo(screen - bar + 0.5), reason: 'the head is cut $why');
  if (sheet.rest.value == SheetRest.low)
    expect(head.bottom, closeTo(screen - bar, 0.5), reason: 'the low place does not end after the head $why');
  if (sheet.rest.value != SheetRest.full) expect(listAt(t), 0, reason: 'a list that is not full is scrolled $why');
  expect(t.takeException(), isNull);
}

void main() {
  setUp(() => sheet = MapSheetController());

  testWidgets('follows the finger, to the pixel', (t) async {
    await open(t);
    final before = sheet.height.value;
    final g = await t.startGesture(const Offset(200, 720));
    await g.moveBy(const Offset(0, -30));
    final from = sheet.height.value;
    await g.moveBy(const Offset(0, -80));
    await t.pump();
    expect(sheet.height.value - from, closeTo(80, 0.5));
    expect(sheet.height.value, greaterThan(before));
    await g.up();
    await t.pumpAndSettle();
    whole(t);
  });

  testWidgets('a flick goes one place on, a hard pull down ends low', (t) async {
    await open(t);
    await t.flingFrom(const Offset(200, 730), const Offset(0, -60), 1500);
    await t.pumpAndSettle();
    expect(sheet.rest.value, SheetRest.half);
    await t.flingFrom(const Offset(200, 600), const Offset(0, -60), 1500);
    await t.pumpAndSettle();
    expect(sheet.rest.value, SheetRest.full);
    await t.dragFrom(const Offset(200, 100), const Offset(0, 900));
    await t.pumpAndSettle();
    expect(sheet.rest.value, SheetRest.low);
    whole(t);
  });

  testWidgets('one pull opens the sheet and then scrolls the list, and back', (t) async {
    await open(t);
    final g = await t.startGesture(const Offset(200, 740));
    for (var i = 0; i < 90; i++) {
      await g.moveBy(const Offset(0, -10));
      await t.pump(const Duration(milliseconds: 8));
    }
    expect(listAt(t), greaterThan(50));
    for (var i = 0; i < 80; i++) {
      await g.moveBy(const Offset(0, 10));
      await t.pump(const Duration(milliseconds: 8));
    }
    expect(listAt(t), 0);
    expect(sheet.height.value, lessThan(800));
    await g.up();
    await t.pumpAndSettle();
    whole(t);
  });

  testWidgets('a moving sheet can be caught', (t) async {
    await open(t);
    sheet.go(SheetRest.full);
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final g = await t.startGesture(const Offset(200, 760));
    await t.pump();
    final caught = sheet.height.value;
    await t.pump(const Duration(milliseconds: 200));
    expect(sheet.height.value, caught);
    await g.up();
    await t.pumpAndSettle();
    whole(t);
  });

  testWidgets('the keyboard never covers the field', (t) async {
    await open(t);
    await t.tap(find.byKey(const Key('field')));
    t.view.viewInsets = const FakeViewPadding(bottom: 336);
    await t.pumpAndSettle();
    expect(sheet.rest.value, SheetRest.full);
    expect(
      t.getRect(find.byKey(const Key('head'))).bottom,
      lessThan(844 - 336 - 200),
      reason: 'room for at least three results',
    );
    expect(t.testTextInput.isVisible, isTrue);
    await t.dragFrom(const Offset(200, 400), const Offset(0, -80));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse, reason: 'a pull closes the keyboard');
    t.view.viewInsets = FakeViewPadding.zero;
    await t.pumpAndSettle();
    whole(t);
  });

  testWidgets('the last row can be read above the bar', (t) async {
    await open(t);
    sheet.go(SheetRest.full);
    await t.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      await t.dragFrom(const Offset(200, 600), const Offset(0, -400));
      await t.pumpAndSettle();
    }
    expect(t.getRect(find.text('row 39')).bottom, lessThanOrEqualTo(844 - bar));
  });

  testWidgets('turning the phone, larger text and a new head keep it whole', (t) async {
    for (final at in SheetRest.values) {
      await open(t);
      sheet.go(at);
      await t.pumpAndSettle();
      for (final (size, text, head) in const [
        (Size(844, 390), 1.0, 110.0),
        (Size(320, 568), 1.6, 110.0),
        (Size(390, 844), 1.0, 190.0),
        (Size(390, 844), 1.0, 60.0),
        (Size(1024, 1366), 1.3, 110.0),
      ]) {
        await open(t, size: size, text: text, head: head);
        expect(sheet.rest.value, at);
        whole(t, '$at $size $text $head');
      }
    }
  });

  testWidgets('a short list, an empty list, and no motion', (t) async {
    for (final rows in [0, 1, 3]) {
      await open(t, rows: rows);
      await t.dragFrom(const Offset(200, 740), const Offset(0, -900));
      await t.pumpAndSettle();
      whole(t, '$rows rows');
      sheet.go(SheetRest.low);
      await t.pumpAndSettle();
      whole(t, '$rows rows');
    }
  });

  testWidgets('five hundred careless pulls never break it', (t) async {
    final r = Random(7);
    await open(t);
    for (var i = 0; i < 500; i++) {
      final top = 844 - sheet.height.value;
      final from = Offset(30 + r.nextDouble() * 330, min(840, top + 4 + r.nextDouble() * (844 - top - 8)));
      final g = await t.startGesture(from);
      final step = (r.nextDouble() - 0.5) * 60;
      for (var k = 0; k < 2 + r.nextInt(8); k++) {
        await g.moveBy(Offset((r.nextDouble() - 0.5) * 20, step + (r.nextDouble() - 0.5) * 30));
        await t.pump(Duration(milliseconds: 4 + r.nextInt(20)));
      }
      r.nextInt(12) == 0 ? await g.cancel() : await g.up();
      // Sometimes the next finger comes before it rests, or the sheet is sent somewhere, or the phone turns.
      if (r.nextInt(3) == 0) await t.pump(Duration(milliseconds: r.nextInt(120)));
      if (r.nextInt(9) == 0) sheet.go(SheetRest.values[r.nextInt(3)]);
      if (r.nextInt(2) == 0) {
        await t.pumpAndSettle();
        expect(
          sheet.height.value,
          closeTo(844 - t.getRect(find.byKey(const Key('head'))).top + MapSheet.handleHeight, 0.6),
        );
        whole(t, 'after pull $i');
      }
    }
    await t.pumpAndSettle();
    whole(t);
  });

  testWidgets('a window over a sheet that still moves comes and goes', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = MapSheetController();
    addTearDown(c.dispose);
    late BuildContext page;
    await t.pumpWidget(
      MaterialApp(
        theme: yfTheme(coloursOf('').$1),
        home: Stack(
          children: [
            ValueListenableBuilder(
              valueListenable: Covered.now,
              builder: (_, e, _) => SizedBox(height: e.bottom),
            ),
            Builder(
              builder: (context) {
                page = context;
                return MapPage(
                  controller: c,
                  head: const SizedBox(height: 60, child: Text('Head')),
                  children: [for (var i = 0; i < 30; i++) SizedBox(height: 50, child: Text('row $i'))],
                );
              },
            ),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    // Many lengths: a height that was counted there and back differs in its last digit only for some of them.
    for (var i = 0; i < 60; i++) {
      final by = (i.isEven ? -1 : 1) * (150 + i * 7.3);
      await t.flingFrom(t.getCenter(find.text('Head')), Offset(0, by), 1500);
      await t.pump(Duration(milliseconds: 20 + i));
      showDialog<void>(context: page, builder: (_) => const Text('Window')).ignore();
      await t.pump(const Duration(milliseconds: 20));
      Navigator.of(page).pop();
      await t.pump(const Duration(milliseconds: 20));
      expect(t.takeException(), isNull, reason: '$by');
      await t.pumpAndSettle();
      expect(Covered.now.value.bottom, closeTo(c.height.value, 0.1));
    }
  });
}
