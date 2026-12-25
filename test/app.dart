import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/app.dart';
import 'package:yfgo/core/db/db.dart' show Table, dbProvider;
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/net/line.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/regions.dart';

import 'net.dart';

/// The built core. CI and `cargo build -p rust_lib_yfgo --manifest-path rust/Cargo.toml` make it.
final coreLibrary =
    Platform.environment['YFGO_CORE'] ??
    'rust/target/debug/${Platform.isWindows
        ? 'rust_lib_yfgo.dll'
        : Platform.isMacOS
        ? 'librust_lib_yfgo.dylib'
        : 'librust_lib_yfgo.so'}';

/// Beside Connaught Place, in the middle of the test region.
const Point delhi = (77.2167, 28.6315);

/// The whole app in a widget test: the real core, the real index and streets of the test region, and a plain field in place
/// of the map. Data comes with [settle], because real work does not run in the time of a test.
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  String? route,
  Object? extra,
  bool region = true,
  Point? at = delhi,
  double words = 1,
  EdgeInsets safe = EdgeInsets.zero,
  List<Override> overrides = const [],
}) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true; // one for each test
  late Directory home;
  await tester.runAsync(() async {
    home = await Directory.systemTemp.createTemp('yfgo');
    Folder.root = home;
    if (region) {
      final to = Folder.folder('regions/delhi');
      for (final f in Directory('test/region/delhi').listSync().whereType<File>()) {
        await f.copy('${to.path}/${f.uri.pathSegments.last}');
      }
    }
    await _letters();
    MeNow.testAt = at;
    // Files that a test before asked for would never come in the time of this one.
    rootBundle.clear();
    YfMap.plain = true;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await startYfgo(core: coreLibrary);
  });
  final native = tester.binding.defaultBinaryMessenger;
  native
    ..setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => ['wifi'])
    ..setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null);
  addTearDown(() {
    MeNow.testAt = null;
    if (home.existsSync()) home.deleteSync(recursive: true);
  });
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = size * 2
    ..padding = FakeViewPadding(top: safe.top * 2, bottom: safe.bottom * 2);
  tester.platformDispatcher.textScaleFactorTestValue = words;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final box = ProviderContainer(
    retry: (_, _) => null, // as in main.dart: nothing asks again by itself
    overrides: [
      ...appOverrides,
      amountsProvider.overrideWithValue(const Amounts()),
      lineProvider.overrideWith(FreeLine.new),
      ...overrides,
    ],
  );
  addTearDown(box.dispose);
  // Opened outside the time of the test, or it would wait for itself.
  await tester.runAsync(() async {
    await box.read(engineProvider.future);
    await box.read(dbProvider).all(Table.vehicles);
  });
  await tester.pumpWidget(UncontrolledProviderScope(container: box, child: const YfgoApp()));
  await tester.pump();
  if (route != null) box.read(routerProvider).push(route, extra: extra);
  await settle(tester);
  return box;
}

/// Lets real work end (the core, files) and draws what came of it.
Future<void> settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Waits for something to be seen: two seconds, or up to eight of the clock on a machine that is busy.
Future<void> until(WidgetTester tester, Finder what) async {
  final clock = Stopwatch()..start();
  for (var i = 0; i < 100 || clock.elapsed < const Duration(seconds: 8); i++) {
    if (what.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Did not come: $what');
}

/// Waits for something to be true, two seconds at most.
Future<void> untilTrue(WidgetTester tester, bool Function() what) async {
  for (var i = 0; i < 100 && !what(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(what(), isTrue);
}

bool _read = false;

/// Real letters and icons in tests, so widths are right.
Future<void> _letters() async {
  if (_read) return;
  _read = true;
  Future<void> load(String family, String file) async {
    final loader = FontLoader(family)..addFont(File(file).readAsBytes().then(ByteData.sublistView));
    await loader.load();
  }

  const from = 'packages/yf_kit/fonts';
  await load('packages/yf_kit/Bricolage', '$from/BricolageGrotesque.ttf');
  for (final kind in ['Regular', 'Bold', 'Fill']) {
    await load('packages/yf_kit/Phosphor$kind', '$from/Phosphor-$kind.ttf');
  }
}

/// All words on the screen, for looking at why a test fails.
String wordsOf(WidgetTester tester) => [
  for (final e in find.byType(RichText).evaluate()) (e.widget as RichText).text.toPlainText(includePlaceholders: false),
].where((s) => s.trim().isNotEmpty && s.runes.first < 0xE000).join(' | ');

/// Pulls the list of the page until something is seen well: below the head and above the button at the bottom.
Future<void> see(WidgetTester tester, Finder what) async {
  final list = find.byWidgetPredicate((x) => x is Scrollable && x.axisDirection == AxisDirection.down).last;
  final h = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  Future<void> pull(double y) async {
    // The list goes on below the screen while the sheet is low.
    final box = tester.getRect(list);
    final from = Offset(box.center.dx, box.top + 40);
    await tester.dragFrom(from, Offset(0, y));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  // From half height the sheet goes up first.
  if (what.evaluate().isEmpty || tester.getCenter(what.first).dy > h * 0.8) {
    await pull(-h * 0.45);
  }
  for (var i = 0; i < 60; i++) {
    if (what.evaluate().isNotEmpty) {
      final y = tester.getCenter(what.first).dy;
      if (y > h * 0.35 && y < h * 0.8) return;
      if (y <= h * 0.35 && i > 0) {
        await pull(60);
        continue;
      }
    }
    await pull(-110);
  }
  if (what.evaluate().isEmpty) fail('Not on the page: $what. Seen: ${wordsOf(tester)}');
}
