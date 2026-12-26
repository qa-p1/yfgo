// How long somebody waits for the map of a place that this device has never seen, with the code of the app and an empty store:
// a jump, as from a search, a zoom with two fingers from a whole country to the street, and then three pulls to the next streets.
// By hand: flutter test tool/far_view.dart [--dart-define=ONLY=Tokyo]. `tool/slow_line.py` puts a slow line before it.
// Which pieces: those that a phone of 390 by 844 shows. The time ends when the last one is there, unpacked, ready to be drawn.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/client.dart';
import 'package:yfgo/core/net/sources.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/world/far.dart';
import 'package:yfgo/world/online.dart';

import '../test/app.dart' show coreLibrary;

const Map<String, Point> cities = {
  'New York': (-73.9857, 40.7484),
  'San Francisco': (-122.4194, 37.7749),
  'London': (-0.1276, 51.5072),
  'Tokyo': (139.7006, 35.6896),
};
const only = String.fromEnvironment('ONLY'), way = String.fromEnvironment('WAY');

/// So long somebody looks at an empty map before they touch it again.
const patience = Duration(seconds: 30);

List<(int, int, int)> seen(Point at, double zoom, {Size view = const Size(390, 844), double aside = 0}) {
  final z = zoom.floor().clamp(0, 15), n = 1 << z, side = 512 * math.pow(2, zoom - z), la = at.$2 * math.pi / 180;
  final w = view.width / side / 2, h = view.height / side / 2;
  final x = (at.$1 + 180) / 360 * n + aside * w * 2;
  final y = (1 - math.log(math.tan(la) + 1 / math.cos(la)) / math.pi) / 2 * n;
  return [
    for (var j = (y - h).floor(); j <= (y + h).floor(); j++)
      for (var i = (x - w).floor(); i <= (x + w).floor(); i++)
        if (j >= 0 && j < n) (z, i % n, j),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final c in cities.entries) {
    for (final how in const ['jump', 'zoom']) {
      if (only.isNotEmpty && only != c.key || way.isNotEmpty && way != how) continue;
      test('$how to ${c.key}', () async {
        HttpOverrides.global = null;
        await Core.open(library: coreLibrary);
        Sources.read(await File('assets/sources.json').readAsString());
        Folder.root = await Directory.systemTemp.createTemp('yfgo');
        FarFile.forget();
        rootBundle.clear();
        final client = YfClient(offline: () => false);
        final box = ProviderContainer(overrides: [clientProvider.overrideWithValue(client)]);
        final pieces = box.read(onlinePiecesProvider), clock = Stopwatch()..start();

        /// Until all of a view is there: the first piece, the last one, and how many never came.
        Future<(int, int, int)> whole(List<(int, int, int)> l) async {
          final from = clock.elapsedMilliseconds, times = <int>[], gone = Completer<void>();
          await Future.wait([
            for (final t in l)
              pieces
                  .piece(t.$1, t.$2, t.$3, gone.future)
                  .timeout(patience)
                  .then((_) => times.add(clock.elapsedMilliseconds - from), onError: (_) {}),
          ]);
          times.sort();
          return (times.firstOrNull ?? -1, times.lastOrNull ?? -1, l.length - times.length);
        }

        if (how == 'zoom') {
          // 2.5 seconds with two fingers. What leaves the screen is not wanted any more.
          for (var i = 0; i < 25; i++) {
            final gone = Completer<void>();
            for (final t in seen(c.value, 6 + (15.2 - 6) * i / 25)) {
              pieces.piece(t.$1, t.$2, t.$3, gone.future).then((_) {}, onError: (_) {});
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
            gone.complete();
          }
        }
        final l = seen(c.value, 15.2);
        final (first, last, missing) = await whole(l);
        final pulls = <int>[];
        for (var i = 1; i <= 3; i++) {
          pulls.add((await whole(seen(c.value, 15.2, aside: i * 1.0))).$2);
        }
        // ignore: avoid_print
        print(
          '>> $how ${c.key}: first of ${l.length} $first ms, whole $last ms${missing > 0 ? ', $missing NEVER CAME' : ''}, '
          'then pulls $pulls ms; ${[for (final a in client.asked.value) '${a.host} ${a.times}x ${a.bytes >> 10} KB'].join(', ')}',
        );
        client.close();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }, timeout: const Timeout(Duration(minutes: 4)));
    }
  }
}
