import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/map/looks/look.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/trips/paper.dart';
import 'package:yfgo/trips/trip.dart';
import 'package:yfgo/world/film.dart';

import '../app.dart';
import '../net.dart';

const _city = Spot(at: delhi, name: 'New Delhi', kind: 'city', source: 'you');
const _janta = Spot(at: (77.2165, 28.6271), name: 'Jantar Mantar', kind: 'sight', source: 'you');
const _baoli = Spot(at: (77.2250, 28.6260), name: 'Agrasen ki Baoli', kind: 'ruins', source: 'you');

Future<List<int>> _photo() async {
  final r = ui.PictureRecorder();
  ui.Canvas(r).drawRect(const ui.Rect.fromLTWH(0, 0, 300, 200), ui.Paint()..color = const ui.Color(0xFF3A7D44));
  final i = await r.endRecording().toImage(300, 200);
  return (await i.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  setUp(() => Clock.now = () => DateTime.fromMillisecondsSinceEpoch(1798165800 * 1000));
  tearDown(() => Clock.now = DateTime.now);

  test('one goes along a line at a steady pace', () {
    final a = Along(const [(77.0, 28.0), (77.01, 28.0), (77.01, 28.02)]);
    expect(
      a.all,
      closeTo(metresBetween((77.0, 28.0), (77.01, 28.0)) + metresBetween((77.01, 28.0), (77.01, 28.02)), 1),
    );
    expect(a.at(-5), ((77.0, 28.0), 0));
    expect(a.at(1e9), ((77.01, 28.02), 2));
    final (p, i) = a.at(a.metres[1] / 2);
    expect(i, 0);
    expect(p.$1, closeTo(77.005, 1e-6));
    // A place alone, and two that are the same.
    expect(Along(const [(1.0, 2.0)]).at(10), ((1.0, 2.0), 0));
    expect(Along(const [(1.0, 2.0), (1.0, 2.0)]).at(0.0).$1, (1.0, 2.0));
  });

  test('a map shows the whole way, also of one place', () {
    final (mid, metres) = frameOf(const [(77.2, 28.6)], 1.5);
    expect((mid, metres), ((77.2, 28.6), 900.0));
    final (m, far) = frameOf(const [(77.0, 28.0), (77.0, 29.0)], 1.5);
    expect(m, (77.0, 28.5));
    expect(far, greaterThan(111000 * 1.5));
  });

  testWidgets('trips-8: a book with a page for all, one for each day, and one for photos', (t) async {
    await pumpApp(t, overrides: [FakeNet().override]);
    await t.runAsync(() async {
      final photos = Folder.folder('photos');
      await File('${photos.path}/a.png').writeAsBytes(await _photo());
      final line = [_janta.at, (77.2200, 28.6262), _baoli.at];
      final parts = <double>[];
      final pdf = await PaperTrip(
        name: 'Two days in Delhi',
        when: '25 to 26 December',
        people: const ['Asha', 'Ben'],
        days: [
          Chapter('Friday', line, const [
            FilmStop(
              _janta,
              at: 0,
              come: 1798168500,
              note: 'Go early, it is quiet then.',
              photos: ['a.png', 'gone.png'],
            ),
            FilmStop(_baoli, at: 2, come: 1798174500),
          ], under: '25 December'),
          Chapter(
            'Saturday',
            const [delhi],
            [for (var i = 0; i < 24; i++) FilmStop(_city, at: 0, note: 'Stop number $i ${'with words ' * 12}')],
          ),
        ],
        hour: (x) => '$x'.substring(6),
        look: Look.of('Paper'),
        photos: photos.path,
        onPart: parts.add,
      ).make();
      final text = latin1.decode(pdf);
      expect(text, startsWith('%PDF-1.4'));
      final n = int.parse(RegExp(r'/Count (\d+)').firstMatch(text)![1]!);
      expect(n, greaterThanOrEqualTo(5), reason: 'the long day goes on over more pages');
      expect(parts.last, 1);
      final out = Platform.environment['YFGO_OUT'];
      if (out != null) await File('$out/book.pdf').writeAsBytes(pdf);
    });
  });

  testWidgets('trips-7: the film flies through the days, stops at places, and ends', (t) async {
    final box = await pumpApp(t, overrides: [FakeNet().override], route: '/trips');
    late String id;
    await t.runAsync(() async {
      final all = box.read(trips);
      id = await all.make(name: 'Delhi', where: _city, first: 20812, days: 2);
      await all.add(id, 0, _janta);
      await all.add(id, 0, _baoli, note: 'The steps');
      await all.add(id, 1, _janta);
      await box.read(yourPlaces).set(_janta, {'note': 'My note'});
    });
    box.read(routerProvider).push('/trips/film', extra: id);
    await until(t, find.bySemanticsLabel('Pause'));
    for (var i = 0; i < 400 && find.text('Jantar Mantar. My note').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('Jantar Mantar. My note'), findsOneWidget);
    // Stopped, it stays where it is.
    await t.tap(find.bySemanticsLabel('Pause'));
    await t.pump(const Duration(seconds: 20));
    expect(find.text('Jantar Mantar. My note'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Play'));
    for (var i = 0; i < 400 && find.text('That was it.').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('That was it.'), findsOneWidget);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    box.read(routerProvider).go('/');
    await settle(t);
    // The book of the same trip.
    box.read(routerProvider).push('/trips/paper', extra: id);
    await until(t, find.text('Make the PDF'));
    expect(find.text('2 places'), findsOneWidget);
    // Without places there is no film.
    late String none;
    await t.runAsync(() async => none = await box.read(trips).make(name: 'Empty', where: _city, first: 20900, days: 1));
    box.read(routerProvider).push('/trips/film', extra: none);
    await until(t, find.text('There is no place in this trip yet.'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}
