// The set of 310 searches in ten cities that tunes the ranking (docs/spec.md). All ten cities are in one index, so a wrong
// city can win: it must not. The places are cut out of the world files by `tool/try_region.dart`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/bridge/api/search.dart';
import 'package:yfgo/core/point.dart' show Point;
import 'package:yfgo/core/rust.dart';

import '../app.dart' show coreLibrary;

void main() {
  test('nine of ten searches have the right place among the first three, and none is led by another city', () async {
    await Core.open(library: coreLibrary);
    final home = await Directory.systemTemp.createTemp('yfgo-cities');
    addTearDown(() => home.deleteSync(recursive: true));
    final files = <String>[];
    for (final f in Directory('test/data/cities').listSync().whereType<File>()) {
      final to = '${home.path}/${f.uri.pathSegments.last.replaceAll('.gz', '')}';
      await File(to).writeAsBytes(gzip.decode(await f.readAsBytes()));
      files.add(to);
    }
    final index = await YfIndex.open(files: files..sort());
    final j = jsonDecode(await File('test/data/searches.json').readAsString()) as Map;
    final cities = (j['cities'] as Map).cast<String, List<Object?>>();
    String flat(String s) => s.toLowerCase().replaceAll(RegExp("[’']"), "'");
    final bad = <String>[], abroad = <String>[], times = <int>[];
    var good = 0;
    final list = (j['searches'] as List).cast<Map<String, Object?>>();
    for (final s in list) {
      final c = cities[s['city']]!;
      final Point me = ((c[0]! as num).toDouble(), (c[1]! as num).toDouble());
      final w = Stopwatch()..start();
      final a = await index.find(
        ask: YfAsk(
          words: '${s['q']}',
          me: me,
          view: YfBounds(west: me.$1 - 0.01, south: me.$2 - 0.01, east: me.$1 + 0.01, north: me.$2 + 0.01),
          when: 1798086600, // a Thursday, 15:00 in Delhi
          language: 'en',
          yours: const [],
          only: const YfFilter(flags: [], open: false, kinds: []),
          without: const [],
          pages: const [],
          limit: 400,
          most: 24,
        ),
        stop: YfStop(),
      );
      times.add(w.elapsedMilliseconds);
      final l = [?a.lead, ...a.near, ...a.far], first = a.lead;
      // Far away may lead only when nothing here is meant at all.
      if (first != null && a.near.isNotEmpty) abroad.add('${s['city']}: ${s['q']} -> ${first.place.name}');
      if (a.near.any((h) => h.metres > 100000)) abroad.add('${s['city']}: ${s['q']}, far things among the near ones');
      final names = (s['names'] as List?)?.cast<String>().map(flat), kinds = (s['kinds'] as List?)?.cast<String>();
      final ok = kinds != null
          ? l.take(3).isNotEmpty && l.take(3).every((h) => kinds.contains(h.place.kind)) ||
                a.kinds.any((k) => kinds.contains(k.id))
          : l
                .take(3)
                .any((h) => [h.place.name, ...h.place.names.map((n) => n.$2)].any((n) => names!.any(flat(n).contains)));
      ok
          ? good++
          : bad.add(
              '${s['city']}: ${s['q']} -> '
              '${l.take(3).map((h) => '${h.place.name}[${h.place.kind}]').join(', ')}'
              '${a.meant == null ? '' : ' meant ${a.meant}'}',
            );
    }
    times.sort();
    printOnFailure('${bad.join('\n')}\nabroad:\n${abroad.join('\n')}');
    if (Platform.environment['YFGO_SAY'] != null) {
      stdout.writeln(
        '$good of ${list.length}, median ${times[times.length ~/ 2]} ms, 95th ${times[times.length * 95 ~/ 100]} ms',
      );
      stdout.writeln('${bad.join('\n')}\nabroad:\n${abroad.join('\n')}');
    }
    expect(good / list.length, greaterThanOrEqualTo(0.97), reason: 'the set may only get better');
    expect(abroad, isEmpty);
  });
}
