import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yf_kit/yf_kit.dart';

import 'core/entries.dart';
import 'core/net/sources.dart';
import 'core/fake.dart';
import 'core/folder.dart';
import 'core/rust.dart';
import 'core/settings.dart';
import 'core/ui/colours.dart';
import 'core/words/words.dart';
import 'map/kinds.dart';
import 'parts.dart';
import 'router.dart';
import 'world/pieces.dart';
import 'world/regions.dart';

/// Everything that must be there before the first frame. All of it is read from the device.
Future<void> startYfgo({String? core}) async {
  await Folder.open();
  await Fake.open();
  await Settings.open();
  await Future.wait([Core.open(library: core), Sources.open(), Kinds.open(), Regions.open()]);
  final own = Settings.early(languageSetting);
  await Words.use(own == 'system' ? PlatformDispatcher.instance.locale.languageCode : own);
}

/// What the providers of the app start with. Tests add theirs.
final appOverrides = [partsProvider.overrideWithValue(parts)];

class YfgoApp extends ConsumerStatefulWidget {
  const YfgoApp({super.key});
  @override
  ConsumerState<YfgoApp> createState() => _YfgoAppState();
}

class _YfgoAppState extends ConsumerState<YfgoApp> {
  @override
  void initState() {
    super.initState();
    Words.changed.addListener(_again);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final p in ref.read(partsProvider)) {
        p.start?.call(ref);
      }
    });
  }

  @override
  void dispose() {
    Words.changed.removeListener(_again);
    super.dispose();
  }

  void _again() => setState(() {});

  @override
  Widget build(BuildContext context) {
    ref.watch(mapPiecesProvider);
    ref.watch(engineProvider);
    final brand = coloursOf(ref.watch(setting(colourSetting)));
    return MaterialApp.router(
      title: 'yfgo',
      debugShowCheckedModeBanner: false,
      key: ValueKey(Words.language),
      theme: yfTheme(brand.$1),
      darkTheme: yfTheme(brand.$2),
      themeMode: switch (ref.watch(setting(themeSetting))) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      locale: Locale(Words.language),
      supportedLocales: [for (final l in Words.languages.keys) Locale(l)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => Directionality(
        textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
        // Words grow up to 1.6 times; beyond that a row no longer fits on a phone.
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: child!),
      ),
    );
  }
}
