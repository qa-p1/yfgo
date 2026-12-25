import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Slider;
import 'package:yf_kit/yf_kit.dart';
import 'package:yfgo/core/bridge/api/view.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/world/drawing.dart';
import 'package:yfgo/make/wall.dart';
import 'package:yfgo/make/web_file.dart';
import 'package:yfgo/map/looks/look.dart';
import 'package:yfgo/map/looks/own.dart';
import 'package:yfgo/map/yf_map.dart';

import '../app.dart';
import '../net.dart';

const cp = (77.2167, 28.6315);

void main() {
  Future<Drawing> drawing(WidgetTester t) async => (await t.runAsync(() => Drawing.bring(cp, 900, 210 / 297)))!;

  testWidgets('make-1: streets become a poster as a picture, a PDF and an SVG', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await settle(t);
    final d = await drawing(t);
    expect(d.empty, isFalse);
    // Small and big streets and buildings are there.
    for (final i in [3, 6, 7]) {
      expect(d.groups[i].ends, isNotEmpty, reason: '$i');
    }
    const plan = Plan(
      wide: 210,
      high: 297,
      look: Look.ink,
      title: 'Dilli <3',
      under: 'a & b',
      marks: [Mark(cp, 'Here')],
    );
    // The middle of the box is in the middle of the picture.
    expect((d.at(cp) - Offset(0.5, d.high / 2)).distance, lessThan(0.001));
    await t.runAsync(() async {
      final f = await writePng(File('${Folder.root.path}/p.png'), plan, d, scale: 4);
      final codec = await ui.instantiateImageCodec(await f.readAsBytes());
      final i = (await codec.getNextFrame()).image;
      expect((i.width, i.height), (840, 1188));
      final data = (await i.toByteData())!;
      // The corner is paper, and not everything is.
      final l = colourOf(Look.ink.land);
      expect(data.getUint8(0), closeTo(l.r * 255, 1));
      final seen = {for (var k = 0; k < data.lengthInBytes; k += 4 * 97) data.getUint32(k)};
      expect(seen.length, greaterThan(4));
      final svg = await svgOf(plan, d);
      expect(svg, contains('Dilli &lt;3'));
      expect(svg, contains(credit));
      expect('<path'.allMatches(svg).length, greaterThan(4));
      final pdf = await pdfOf(plan, d), text = latin1.decode(pdf);
      expect(text, startsWith('%PDF-1.4'));
      // The list at the end says where each part begins.
      final at = int.parse(RegExp(r'startxref\n(\d+)').firstMatch(text)![1]!);
      expect(text.substring(at), startsWith('xref'));
      final starts = [
        for (final m in RegExp(r'^(\d{10}) 00000 n', multiLine: true).allMatches(text.substring(at))) int.parse(m[1]!),
      ];
      for (final (i, s) in starts.indexed) {
        expect(text.substring(s), startsWith('${i + 1} 0 obj'));
      }
      await File('${Directory.systemTemp.path}/yfgo-test.pdf').writeAsBytes(pdf);
    });
  });

  testWidgets('make-7: one file for a website, in which nothing of the names can run', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await settle(t);
    final d = await drawing(t);
    final map = await t.runAsync(() => webMap(d, Look.calm));
    final page = webFile(
      title: 'Us </title><script>',
      map: map!,
      high: d.high,
      look: Look.calm,
      places: const [WebPlace('</script><b>x', 'note', 0.5, 0.5)],
    );
    expect('<script>'.allMatches(page).length, 1);
    expect('</script>'.allMatches(page).length, 1);
    expect(page, isNot(contains('http://www.w3.org/1999')));
    expect(RegExp('(src|href)="http').allMatches(page).length, 1); // the licence
    await t.runAsync(() => File('${Directory.systemTemp.path}/yfgo-test.html').writeAsString(page));
  });

  test('make-3: words stay readable on any three colours', () {
    for (final land in const [0xFFFFFFFF, 0xFF000000, 0xFF808080, 0xFFE91E63, 0xFF0D1B2A, 0xFFFFF176]) {
      final l = lookOf(land: Color(land), water: const Color(0xFF3366FF), road: const Color(0xFFFFFFFF));
      expect(yfContrast(colourOf(l.text), colourOf(l.land)), greaterThan(4.4), reason: land.toRadixString(16));
      expect(Look.fromJson(l.toJson()).water, '#3366ff');
    }
    // A picture of mostly sand with some sea.
    final c = coloursIn([
      for (var i = 0; i < 900; i++) ...[230, 210, 170, 255],
      for (var i = 0; i < 200; i++) ...[20, 90, 200, 255],
    ]);
    expect(c.water.b, greaterThan(c.water.r + 0.3));
    expect(c.land.computeLuminance(), greaterThan(0.6));
    expect(coloursIn(const []).land, colourOf(Look.calm.land));
  });

  testWidgets('make-6: the wallpaper follows the light', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    // In Delhi the sun is highest at about 06:45 UTC.
    const noon = 1782024300;
    expect(lightAt(cp, noon).name, 'Calm');
    expect(lightAt(cp, noon + 12 * 3600).name, 'Night');
    final looks = {for (var h = 0; h < 24; h++) lightAt(cp, noon + h * 3600).land};
    expect(looks.length, greaterThan(4));
  });

  testWidgets('make-5: a piece of the city is one closed solid', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await settle(t);
    final b = await t.runAsync(() async {
      final d = await Drawing.bring(cp, 500, 1);
      final m = await YfModel.flat(
        bounds: d.box,
        pieces: const [],
        wish: const YfModelWish(side: 100, plate: 2, higher: 1),
      );
      return m.stl();
    });
    expect(b!.length, greaterThan(84));
  });

  testWidgets('make-2: a heart on the streets of the test region', (t) async {
    await pumpApp(t, route: '/make/run', size: const Size(390, 1500), overrides: [FakeNet().override]);
    await until(t, find.textContaining('it fits'));
    expect(t.widget<YfPrimaryButton>(find.byType(YfPrimaryButton)).onTap, isNotNull);
    await t.tap(find.text('Letters'));
    await settle(t);
    expect(find.text('Choose what to draw.'), findsOneWidget);
  });

  testWidgets('the look page gives the map its colours, and "Use it" keeps them', (t) async {
    final box = await pumpApp(t, route: '/make/look', size: const Size(390, 1200), overrides: [FakeNet().override]);
    await settle(t);
    await t.drag(find.byType(Slider).first, const Offset(80, 0));
    await t.pump();
    await t.tap(find.text('Use it for my map'));
    await settle(t);
    expect(box.read(setting(lookSetting)), 'Own');
    expect(box.read(setting(ownLook))['land'], isNotNull);
  });

  testWidgets('every page opens on the smallest phone with large words', (t) async {
    for (final r in ['poster', 'party', 'run', 'look', 'city', 'wallpaper', 'web']) {
      await pumpApp(t, route: '/make/$r', size: const Size(320, 568), words: 1.6, overrides: [FakeNet().override]);
      await settle(t);
      expect(t.takeException(), isNull, reason: r);
      await t.pumpWidget(const SizedBox());
    }
  });
}
