import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/opened.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/desk/addresses.dart';
import 'package:yfgo/desk/command.dart';
import 'package:yfgo/desk/tabs.dart';
import 'package:yfgo/map/hands.dart';
import 'package:yfgo/map/layers/layer.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/drawing.dart';

import '../app.dart';
import '../net.dart';

void main() {
  const wide = Size(1280, 800);
  String at(ProviderContainer b) => b.read(routerProvider).state.uri.path;

  Future<void> press(
    WidgetTester t,
    LogicalKeyboardKey k, {
    bool strong = false,
    bool shift = false,
    String? sign,
  }) async {
    if (strong) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(k, character: sign);
    await t.sendKeyUpEvent(k);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (strong) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(t);
  }

  testWidgets('pc-1: keys go everywhere, and a letter in a field is a letter', (t) async {
    final box = await pumpApp(t, size: wide, overrides: [FakeNet().override]);
    await settle(t);
    await press(t, LogicalKeyboardKey.digit3, sign: '3');
    expect(at(box), '/saved');
    await press(t, LogicalKeyboardKey.keyM, sign: 'm');
    expect(at(box), '/layers');
    await press(t, LogicalKeyboardKey.escape);
    expect(at(box), '/saved');
    await press(t, LogicalKeyboardKey.slash, sign: '/');
    expect(at(box), '/search');
    await t.tap(find.byType(EditableText).first);
    await t.pump();
    await press(t, LogicalKeyboardKey.keyM, sign: 'm');
    expect(at(box), '/search');
    // The first Esc lets go of the field, the second one leaves the page.
    await press(t, LogicalKeyboardKey.escape);
    await press(t, LogicalKeyboardKey.escape);
    expect(at(box), '/saved');
    final hands = box.read(mapProvider)..cam.value = const Cam((77.2, 28.6), 14);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(hands.cam.value!.at.$1, greaterThan(77.2));
  });

  testWidgets('pc-2: Ctrl K finds a tool, a page and a place', (t) async {
    final box = await pumpApp(t, size: wide, overrides: [FakeNet().override]);
    await settle(t);
    await press(t, LogicalKeyboardKey.keyK, strong: true);
    expect(find.byType(CommandField), findsOneWidget);
    await t.enterText(find.descendant(of: find.byType(CommandField), matching: find.byType(EditableText)), 'measu');
    await t.pump();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(find.byType(CommandField), findsNothing);
    expect(at(box), '/measure');
    await press(t, LogicalKeyboardKey.keyK, strong: true);
    await t.enterText(
      find.descendant(of: find.byType(CommandField), matching: find.byType(EditableText)),
      'jantar mantar',
    );
    await until(t, find.descendant(of: find.byType(CommandField), matching: find.textContaining('Jantar Mantar')));
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.escape);
    expect(find.byType(CommandField), findsNothing);
  });

  test('pc-2: the start of a name counts more than a word inside', () {
    expect(nameFit('Measure', '', 'mea'), greaterThan(nameFit('Tape measure', '', 'mea')));
    expect(nameFit('Poster', 'print wall', 'wall'), 1);
    expect(nameFit('Poster', '', 'zzz'), 0);
  });

  testWidgets('pc-4: each map keeps its place, its look, its layers and its page', (t) async {
    final box = await pumpApp(t, size: wide, overrides: [FakeNet().override]);
    await settle(t);
    final hands = box.read(mapProvider)..cam.value = const Cam((77.2, 28.6), 14);
    final set = box.read(settingsProvider.notifier);
    box.read(routerProvider).push('/layers').ignore();
    await settle(t);
    await press(t, LogicalKeyboardKey.keyT, strong: true);
    expect(box.read(tabsProvider).all.length, 2);
    expect(at(box), '/');
    hands.cam.value = const Cam((2.35, 48.85), 12);
    set
      ..put(lookSetting, 'Paper')
      ..put(layersOn, ['rail']);
    await press(t, LogicalKeyboardKey.tab, strong: true);
    expect(box.read(tabsProvider).now, 0);
    expect(set.get(lookSetting), isNot('Paper'));
    expect(set.get(layersOn), isEmpty);
    expect(at(box), '/layers');
    expect(hands.cam.value!.at.$1, closeTo(77.2, 0.001));
    await press(t, LogicalKeyboardKey.tab, strong: true);
    expect(set.get(lookSetting), 'Paper');
    expect(hands.cam.value!.at.$1, closeTo(2.35, 0.001));
    // With one left there is no strip.
    await press(t, LogicalKeyboardKey.keyW, strong: true);
    expect(box.read(tabsProvider).all, isEmpty);
    expect(at(box), '/layers');
  });

  test('pc-5: columns, tables and coordinates are read', () {
    expect(readAddresses('12 Janpath, New Delhi\n\nRed Fort, Delhi\r\n').map((a) => a.text), [
      '12 Janpath, New Delhi',
      'Red Fort, Delhi',
    ]);
    final t = readAddresses('Name,Address,City\nAsha,"12, Janpath",New Delhi\nRavi,Karol Bagh,New Delhi');
    expect(t.first.name, 'Asha');
    expect(t.first.text, '12, Janpath, New Delhi');
    final c = readAddresses('name;lat;lon\nTea;28.63;77.21\nNone;;');
    expect(c.first.spot!.at, (77.21, 28.63));
    expect(c[1].spot, isNull);
    expect(readAddresses('Shop\t5 Main Road\nInn\t7 Main Road').last.text, 'Inn, 7 Main Road');
    expect(readAddresses(''), isEmpty);
    expect(readAddresses(List.filled(900, 'Janpath').join('\n')).length, mostLines);
    expect(cutLine('a,"b, ""c""",d', ','), ['a', 'b, "c"', 'd']);
  });

  testWidgets('pc-3, pc-5: a dropped table becomes places, and what is not sure asks', (t) async {
    final box = await pumpApp(t, size: const Size(1280, 1400), overrides: [FakeNet().override]);
    await settle(t);
    late String path;
    await t.runAsync(
      () async => path = (await File(
        '${(await Directory.systemTemp.createTemp('desk')).path}/a.csv',
      ).writeAsString('name,address\nSky,"Jantar Mantar, New Delhi"\nLost,Qwxzzy 99\n')).path,
    );
    Opened.give(Opened(path: path, name: 'a.csv'));
    await until(t, find.text('One needs a look'));
    expect(at(box), '/addresses');
    expect(find.text('1. Sky'), findsOneWidget);
    expect(find.text('2. Lost'), findsOneWidget);
    expect(find.text('Keep as a list'), findsOneWidget);
  });

  testWidgets('pc-6: the sheet has names, a scale and a PDF that opens', (t) async {
    await pumpApp(t, route: '/print', size: const Size(390, 1800), overrides: [FakeNet().override]);
    await until(t, find.textContaining('One centimetre on the paper is'));
    final d = (await t.runAsync(() => Drawing.bring(delhi, 1940, 194 / 265)))!;
    expect(d.names.where((n) => n.rank > 2), isNotEmpty);
    expect(roundUnder(580), 500);
    expect(roundUnder(199), 100);
    expect(roundUnder(2.4), 2);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['/addresses', '/shortcuts', '/print']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
