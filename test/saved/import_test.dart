import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/map/layers/layer.dart';
import 'package:yfgo/map/yf_map.dart';
import 'package:yfgo/saved/import.dart';
import 'package:yfgo/saved/sketch.dart';

import '../app.dart';
import '../net.dart';

const starred = {
  'type': 'FeatureCollection',
  'features': [
    {
      'type': 'Feature',
      'geometry': {
        'type': 'Point',
        'coordinates': [77.2295, 28.6129],
      },
      'properties': {
        'date': '2024-01-02T10:00:00Z',
        'google_maps_url': 'http://maps.google.com/?cid=1',
        'location': {'name': 'India Gate', 'address': 'Kartavya Path\nNew Delhi', 'country_code': 'IN'},
        'Comment': 'At sunset',
      },
    },
    {
      'type': 'Feature',
      'geometry': {
        'type': 'Point',
        'coordinates': [0, 0],
      },
      'properties': {
        'google_maps_url':
            'https://www.google.com/maps/place/Jantar+Mantar/data=!4m2!3m1!1s0x390ce2daa9eb4d0b:0x717971125923e5d',
        'location': {'name': 'Jantar Mantar'},
      },
    },
  ],
};

const wantToGo =
    'Title,Note,URL,Tags,Comment\n,,,,\nRajiv Chowk,"with, Asha",https://www.google.com/maps/place/x/data=!4m2!3m1!1s0x390ce2daa9eb4d0b:0x717971125923e5d,,"go ""early"""\n'
    'Pin,,"https://www.google.com/maps/search/28.6300,77.2100",,\n';

Future<String> zipped() async {
  final a = Archive();
  void add(String name, String text) => a.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add('Takeout/Maps (your places)/Saved Places.json', jsonEncode(starred));
  add('Takeout/Saved/Want to go.csv', wantToGo);
  add('Takeout/Saved/empty.csv', 'Title,Note,URL,Tags,Comment\n');
  add('Takeout/archive_browser.html', '<html></html>');
  add('Takeout/broken.json', '{');
  final f = File('${(await Directory.systemTemp.createTemp('yfgo')).path}/takeout.zip');
  await f.writeAsBytes(ZipEncoder().encodeBytes(a));
  return f.path;
}

void main() {
  test('a cell in a link of Google says where a place is', () {
    // Known places and the numbers in their public links.
    for (final (hex, Point at, off) in const [
      ('0x390ce2daa9eb4d0b', (77.22951, 28.61293), 60.0),
      ('0x39747121d702ff6d', (78.04214, 27.17514), 400.0),
      ('0x132f61b6532013ad', (12.49223, 41.89021), 400.0),
      ('0x89c25090129c363d', (-74.0445, 40.68925), 900.0),
    ]) {
      expect(metresBetween(cellAt(hex)!, at), lessThan(off), reason: hex);
    }
    expect(cellAt('zz'), isNull);
    expect(cellAt('0xffffffffffffffff'), isNull);
  });

  test('links say where they lead, or that they only say about', () {
    expect(whereIn('https://www.google.com/maps/search/28.6300,77.2100'), ((77.21, 28.63), true));
    expect(whereIn('https://www.google.com/maps/@28.5,77.1,15z'), ((77.1, 28.5), true));
    expect(whereIn('https://maps.google.com/?q=-33.86%2C151.2'), ((151.2, -33.86), true));
    expect(whereIn('https://x/data=!3m1!4b1!4m5!3m4!1s0x390ce2daa9eb4d0b:0x7!8m2!3d28.61!4d77.22'), (
      (77.22, 28.61),
      true,
    ));
    expect(whereIn('https://www.google.com/maps/place/x/data=!4m2!3m1!1s0x390ce2daa9eb4d0b:0x7')!.$2, isFalse);
    expect(whereIn('https://maps.google.com/?cid=123'), isNull);
    expect(whereIn('100%'), isNull);
  });

  testWidgets('saved-2: a Takeout as it is: lists stay lists, notes stay, twice brings nothing twice', (t) async {
    late String path;
    await t.runAsync(() async => path = await zipped());
    final box = await pumpApp(
      t,
      route: '/import',
      extra: (path, 'takeout.zip'),
      size: const Size(390, 1600),
      overrides: [FakeNet().override],
    );
    box
      ..listen(yourPlacesProvider, (_, _) {})
      ..listen(listsProvider, (_, _) {});
    await until(t, find.text('Bring 4 places'));
    expect(find.text('Saved Places'), findsOneWidget);
    expect(find.text('Want to go'), findsOneWidget);
    await t.tap(find.byType(YfPrimaryButton));
    await until(t, find.text('4 places are new here.'));
    await untilTrue(t, () => box.read(yourPlacesProvider).length == 4);
    final all = box.read(yourPlacesProvider);
    final gate = all.firstWhere((y) => y.title == 'India Gate');
    expect((gate.saved, gate.note, gate.lists.length), (true, 'At sunset', 0));
    final list = box.read(listsProvider).single;
    expect(list.name, 'Want to go');
    final chowk = all.firstWhere((y) => y.title == 'Rajiv Chowk');
    expect(chowk.note, 'with, Asha\ngo "early"');
    expect(chowk.lists, [list.id]);
    // The real station, and not the middle of the cell.
    expect(metresBetween(chowk.spot.at, (77.2195, 28.6328)), lessThan(400));
    // The same file again.
    await t.runAsync(() async {
      final n = await box.read(yourPlaces).bring([
        (gate.spot, {'saved': true, 'note': 'other'}),
      ]);
      expect(n, 0);
    });
    await settle(t);
    expect(box.read(yourPlacesProvider).length, 4);
    expect(box.read(yourPlacesProvider).firstWhere((y) => y.title == 'India Gate').note, 'At sunset');
  });

  testWidgets('three thousand places come in one go', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override]);
    box.listen(yourPlacesProvider, (_, _) {});
    await t.runAsync(() async {
      final c = Stopwatch()..start();
      final n = await box.read(yourPlaces).bring([
        for (var i = 0; i < 3000; i++)
          (Spot(at: (77 + (i % 60) * 0.004, 28 + (i ~/ 60) * 0.004), name: 'P $i'), {'saved': true}),
      ]);
      expect(n, 3000);
      expect(c.elapsedMilliseconds, lessThan(12000));
    });
    await settle(t);
    expect(box.read(yourPlacesProvider).length, 3000);
  });

  testWidgets('saved-7: what is drawn stays as a layer, and goes when it is taken away', (t) async {
    final box = await pumpApp(t, route: '/sketch', size: const Size(390, 1600), overrides: [FakeNet().override]);
    box.listen(sketchesProvider, (_, _) {});
    await settle(t);
    await t.runAsync(
      () => box
          .read(sketchBook)
          .keep(const Sketch(what: SketchWhat.area, line: [(77.2, 28.6), (77.21, 28.6), (77.21, 28.61)], text: 'Camp')),
    );
    await settle(t);
    expect(find.text('Camp'), findsOneWidget);
    expect(box.read(settingsProvider.notifier).get(layersOn), contains('sketch'));
    final drawn = box.read(mapProvider).sources['sketch']!;
    expect(jsonEncode(drawn), contains('Polygon'));
    await t.runAsync(() => box.read(sketchBook).drop(box.read(sketchesProvider).single.id));
    await settle(t);
    expect(find.text('Camp'), findsNothing);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['/import', '/saved/export', '/sketch']) {
      await pumpApp(t, route: r, size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
