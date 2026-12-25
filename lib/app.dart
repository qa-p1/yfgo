import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'bike/record_page.dart';
import 'core/entries.dart';
import 'core/fake.dart';
import 'core/folder.dart';
import 'core/frames.dart';
import 'core/net/sources.dart';
import 'core/link/live.dart';
import 'core/link/same.dart';
import 'core/opened.dart';
import 'core/rust.dart';
import 'core/settings.dart';
import 'core/ui/colours.dart';
import 'core/ui/messages.dart';
import 'core/words/words.dart';
import 'directions/next_card.dart';
import 'fix/here.dart';
import 'fun/discover.dart';
import 'fun/hunt.dart';
import 'guide/guide_service.dart';
import 'guide/home.dart';
import 'home_page.dart';
import 'map/kinds.dart';
import 'map/yf_map.dart';
import 'parts.dart';
import 'router.dart';
import 'search/home_near.dart';
import 'sky/warnings_page.dart';
import 'system/quiet_card.dart';
import 'together/sent_card.dart';
import 'together/share_page.dart';
import 'transit/ride_page.dart';
import 'transit/riding.dart';
import 'walk/guide_page.dart';
import 'world/files.dart';
import 'world/pieces.dart';
import 'world/regions.dart';

/// Everything that must be there before the first frame. All of it is read from the device.
Future<void> startYfgo({String? core}) async {
  await Folder.open();
  await Fake.open();
  await Settings.open();
  Future<void> timed(String name, Future<void> f) => f.then((_) => Frames.mark(name));
  await Future.wait([
    timed('core', Core.open(library: core)),
    timed('sources', Sources.open()),
    timed('kinds', Kinds.open()),
    timed('regions', Regions.open()),
  ]);
  final own = Settings.early(languageSetting);
  await Words.use(own == 'system' ? PlatformDispatcher.instance.locale.languageCode : own);
}

/// `yfgo://home` and the like: shortcuts of the system, long presses on the icon, and what one says to the phone. Null for
/// links to places.
String? shortcut(String text) {
  final u = Uri.tryParse(text.trim());
  if (u == null || !u.isScheme('yfgo')) return null;
  return switch (u.host) {
    'home' => '/go?to=home&start=1',
    'work' => '/go?to=work&start=1',
    'parked' => '/parked',
    'search' => '/search',
    'record' => '/record',
    'departures' => '/departures',
    'diary' => '/diary',
    _ => null,
  };
}

/// What the providers of the app start with. Tests add theirs.
final appOverrides = [
  partsProvider.overrideWithValue(parts),
  nextChip.overrideWith(nextChipOf),
  homeCards.overrideWith(
    (ref) => const [
      WarningNear(),
      QuietRuns(),
      SentHere(),
      NextCard(),
      LiveRuns(),
      GuideRuns(),
      TalesRun(),
      RecordRuns(),
      RideRuns(),
      StillHere(),
      SomethingNew(),
      HomeNear(),
    ],
  ),
];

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
      Opened.listen(_opened);
      // It rings for a stop: the page with "I am awake" comes to the top.
      ref.listenManual(ridingProvider.select((v) => v?.ringing ?? ''), (_, stop) {
        final router = ref.read(routerProvider);
        if (stop.isNotEmpty && mounted && router.state.uri.path != '/ride') router.push('/ride');
      });
      // A guidance that ran when the app was killed goes on by itself.
      ref.read(guideProvider.notifier).goOn().then((on) {
        if (on && mounted) ref.read(routerProvider).push('/guide');
      });
    });
  }

  @override
  void dispose() {
    Words.changed.removeListener(_again);
    super.dispose();
  }

  /// A file goes to the page of files, a picture to the one that reads places out of it, and a link or an address to search.
  void _opened(Opened x) {
    if (!mounted) return;
    final router = ref.read(routerProvider);
    if (Same.read(x.text) != null) return unawaited(router.push('/same', extra: x.text));
    if (Hunt.read(x.text) != null) return unawaited(router.push('/hunt/play', extra: x.text));
    if (secretOf(x.text) != null) return unawaited(router.push('/live', extra: x.text));
    if (!x.isFile) {
      router.push(shortcut(x.text) ?? '/search?q=${Uri.encodeQueryComponent(x.text)}');
      return;
    }
    x.isPicture
        ? router.push('/search/picture', extra: x.path)
        : x.isPacked
        ? router.push('/import', extra: (x.path, x.name))
        : x.isList
        ? router.push('/addresses', extra: x.path)
        : router.push('/file', extra: OpenedFile(x.path, x.name));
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
      theme: lookOf(brand.$1),
      darkTheme: lookOf(brand.$2),
      themeMode: switch (ref.watch(setting(themeSetting))) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => eveningNow(ref) ? ThemeMode.dark : ThemeMode.system,
      },
      locale: Locale(Words.language),
      supportedLocales: [for (final l in Words.languages.keys) Locale(l)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => Directionality(
        textDirection: Words.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
        // Words grow up to 1.6 times; beyond that a row no longer fits on a phone.
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: Messages(child: child!)),
      ),
    );
  }
}
