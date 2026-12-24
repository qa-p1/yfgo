import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/app.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/location.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/words/amounts.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/world/regions.dart';

/// The built core. CI and `cargo build -p rust_lib_yfgo --manifest-path rust/Cargo.toml` make it.
final coreLibrary =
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
    YfMap.plain = true;
    await startYfgo(core: coreLibrary);
  });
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
    overrides: [...appOverrides, amountsProvider.overrideWithValue(const Amounts()), ...overrides],
  );
  addTearDown(box.dispose);
  // Opened outside the time of the test, or it would wait for itself.
  await tester.runAsync(() => box.read(engineProvider.future));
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

/// Waits for something to be seen, two seconds at most.
Future<void> until(WidgetTester tester, Finder what) async {
  for (var i = 0; i < 100; i++) {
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
