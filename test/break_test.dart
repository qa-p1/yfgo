@Tags(['break'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart' hide Table;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yfgo/core/tones.dart';
import 'package:yfgo/core/bridge/api/route.dart' show YfBy;
import 'package:yfgo/core/db/db.dart' show Table, dbProvider;
import 'package:yfgo/core/entries.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/garage.dart';
import 'package:yfgo/core/lists.dart';
import 'package:yfgo/core/point.dart';
import 'package:yfgo/core/rust.dart';
import 'package:yfgo/core/settings.dart';
import 'package:yfgo/core/spot.dart';
import 'package:yfgo/core/yours.dart';
import 'package:yfgo/directions/directions.dart';
import 'package:yfgo/guide/voice.dart';
import 'package:yfgo/router.dart';
import 'package:yfgo/search/search.dart';
import 'package:yfgo/transit/tickets.dart';
import 'package:yfgo/trips/trip.dart';
import 'package:yfgo/world/files.dart';
import 'package:yfgo/world/trip_page.dart';
import 'package:yfgo/world/ways.dart';
import 'package:yfgo/world/wiki.dart';

import 'app.dart';
import 'net.dart';

/// Somebody who wants to break the app: opens every page and presses, holds, pulls and types without sense, while the
/// internet is gone or answers nonsense, the device does not know where it is, the screen is small and the words are large.
///
/// `BREAK=7` is another way of being senseless, `BREAK_PART=0/4` one quarter of it, `BREAK_ONLY=/trips` one page.
void main() {
  // This machine has no system for sounds. What is said is written down.
  setUp(() {
    Voice.kept = [];
    Loop.kept = [];
  });
  tearDown(() {
    Voice.kept = null;
    Loop.kept = null;
  });
  final env = Platform.environment;
  final seed = int.parse(env['BREAK'] ?? '1'), steps = int.parse(env['BREAK_STEPS'] ?? '7'), only = env['BREAK_ONLY'];
  final part = (env['BREAK_PART'] ?? '0/1').split('/').map(int.parse).toList();

  const nonsense = [
    '',
    'null',
    '[]',
    '{}',
    '<html><body>Sign in to the Wi-Fi</body></html>',
    '{"a": [1, 2',
    '[{"current": null}]',
    '{"features": [{"type": "Feature"}], "routes": [{}], "elements": [{}], "results": [null], "hourly": {"time": [1]}}',
  ];
  final worlds = <(String, Size, double, Point?, bool, void Function(FakeNet), Object?)>[
    ('nothing is found', const Size(390, 844), 1, delhi, true, (_) {}, null),
    ('no connection, no place, no saved area', const Size(390, 844), 1, null, false, (n) => n.dead = true, null),
    ('small, large words', const Size(320, 568), 2, delhi, true, (n) => n.offline = true, null),
    ('nonsense, wide', const Size(1180, 760), 1.3, delhi, true, (_) {}, nonsense),
    ('nonsense, on its side', const Size(740, 360), 1, (179.98, -16.8), false, (_) {}, nonsense),
    ('faults of servers', const Size(390, 844), 1.15, (-73.98, 40.75), false, (_) {}, 503),
  ];

  for (final (wi, (name, size, words, at, region, set, answer)) in worlds.indexed) {
    if (wi % part[1] != part[0]) continue;
    testWidgets('nothing breaks: $name', (t) async {
      final dice = Random(seed * 100 + wi), wrong = <String, String>{}, done = <String>[];
      var where = '';
      void fault(Object e, StackTrace? s) {
        final ours = '$s'.split('\n').where((l) => l.contains('package:yfgo/') && !l.contains('/bridge/')).firstOrNull;
        final what = '$e'.split('\n').where((l) => l.trim().isNotEmpty).take(4).join(' | ');
        final from = ours?.replaceAll(RegExp(r'^#\d+\s+'), '') ?? '';
        wrong.putIfAbsent('$from ${from.isEmpty || '$e'.contains('overflow') ? what : ''}', () {
          return '$where after ${done.join(', ')}\n    $what\n    $from';
        });
      }

      final old = FlutterError.onError;
      FlutterError.onError = (d) {
        // Which widget it was says more than the place in the framework.
        final file = RegExp(r'\w+:file://\S*?/(lib/[\w/]+\.dart:\d+)')
            .allMatches(d.toString())
            .map((m) => m[1])
            .join(' ');
        fault('${d.exceptionAsString()} $file', d.stack);
      };
      final net = FakeNet({
        if (answer is int) '': answer,
        if (answer is List<String>) '': (FakeAsk _) => answer[dice.nextInt(answer.length)],
      });
      set(net);
      // What fails while nobody waits for it ends here too, and not the test.
      await runZonedGuarded(() async {
        final box = await pumpApp(t, size: size, words: words, at: at, region: region, overrides: [net.override]);
        if (net.offline) box.read(settingsProvider.notifier).put(onlyOffline, true);
        final router = box.read(routerProvider);
        final routes = [
          for (final p in box.read(partsProvider))
            for (final r in p.routes)
              if (r is GoRoute) ...{
                r.path.replaceAll(RegExp(r':\w+'), 'x1'),
                if (r.path.contains(':id')) r.path.replaceAll(':id', 'delhi'),
                if (r.path.contains(':kind')) r.path.replaceAll(':kind', 'cafe'),
              },
          for (final r in roots) r,
        ].where((r) => only == null || r == only).toList();
        final places = [
          const Spot(at: (77.2165, 28.6271), name: 'Jantar Mantar', kind: 'sight', source: 'openstreetmap'),
          Spot(at: (77.21, 28.63), name: 'A name without an end ' * 12, kind: 'restaurant', source: 'you'),
          const Spot(at: (-179.999, 84.9), name: '', kind: 'not a kind', source: ''),
          const Spot(at: (0, 0), name: '👩‍👩‍👧‍👦 مطعم 東京 \u200f', kind: 'cafe', source: 'link'),
        ];

        // A whole life in the app, so that every page has something to break.
        late String trip, stop, car, list, track;
        Way? way;
        await t.runAsync(() async {
          final db = box.read(dbProvider), all = box.read(trips), now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          trip = await all.make(name: 'Delhi', where: places[0], first: now ~/ 86400, days: 3);
          stop = await all.add(trip, 0, places[0], time: 600);
          await all.add(
            trip,
            0,
            const Spot(at: (77.2295, 28.6129), name: 'India Gate', kind: 'monument', source: 'you'),
          );
          await all.add(trip, 1, places[1], note: 'Long ' * 60);
          car = await db.put(
            Table.vehicles,
            const MyVehicle(name: 'Car', per100: 6, holds: 40, left: 0.5, service: 2000000000).toJson(),
          );
          for (final (i, km) in const [1000.0, 1500.0, 1500.0, 900.0].indexed) {
            await db.put(Table.fills, {
              'vehicle': car,
              'when': now - i * 86400,
              'km': km,
              'units': 30.0,
              'money': 3000.0,
              'full': true,
            });
          }
          list = await box.read(placeLists).make('Food');
          for (final p in places.take(3)) {
            await box.read(yourPlaces).set(p, {'saved': true, 'note': 'x'});
            await box.read(recents).add(spot: p);
          }
          await box.read(placeLists).put(places[0], list, on: true);
          await box.read(yourPlaces).role(places[0], 'home');
          track = await db.put(Table.tracks, {
            'name': 'Ride',
            'by': 'bike',
            'when': now - 9000,
            'metres': 0,
            'seconds': 0,
          });
          await db.put(Table.alerts, {
            'is': 'remind',
            'words': 'Milk',
            'spot': places[0].toJson(),
            'near': 200,
            'on': true,
          });
          await Tickets.keep(db, const Ticket(id: '', name: 'Metro', code: 'https://x.y/1', station: 'Rajiv Chowk'));
          await File('${Folder.root.path}/a.gpx').writeAsString('<gpx><trk><trkseg></trkseg></trk></gpx>');
          await File('${Folder.root.path}/b.geojson').writeAsString('{"type":"FeatureCollection","features":[null]}');
          try {
            way =
                (await box
                        .read(wayFinderProvider)
                        .find(const WayAsk(stops: [delhi, (77.2295, 28.6129)], by: YfBy.car), YfStop()))
                    .first;
          } on Object {
            way = null; // no streets here
          }
        });

        /// What a page is given in the app, by its address. Sometimes nothing, as after the system closed the app.
        Object? given(String r) {
          final p = places[dice.nextInt(places.length)], w = way;
          if (dice.nextInt(5) == 0) return null;
          return switch (r) {
            '/trips/new' || '/trips/bookings' || '/trips/money' || '/trips/pack' => dice.nextBool() ? trip : 'gone',
            '/trips/stop' => dice.nextInt(3) > 0 ? stop : 'gone',
            '/trips/fill' => (trip, dice.nextInt(4)),
            '/trips/book' || '/trips/pay' => (dice.nextBool() ? trip : 'gone', ''),
            '/garage/edit' || '/garage/fill' || '/garage/range' => dice.nextInt(3) > 0 ? car : 'gone',
            '/saved/list' => dice.nextInt(3) > 0 ? list : 'gone',
            '/record/kept' => track,
            '/place/photos' => (p, dice.nextInt(3)),
            '/place/story' => const Story(title: 'A', text: '', language: 'en', link: 'not a link'),
            '/along' => AlongAsk(line: w?.line ?? const [delhi], to: p.at),
            '/file' => OpenedFile(
              '${Folder.root.path}/${const ['a.gpx', 'b.geojson', 'none.kml'][dice.nextInt(3)]}',
              'x',
            ),
            '/directions' => DirectionsAsk(
              to: p,
              from: dice.nextBool() ? places[0] : null,
              by: YfBy.values[dice.nextInt(YfBy.values.length)],
            ),
            '/guide' => w == null ? null : Going(way: w, to: p),
            '/walk/guide' => w,
            '/rain' => w,
            '/fuel' => w?.line,
            '/charging' => (const WayAsk(stops: [delhi, (77.2295, 28.6129)], by: YfBy.car), p),
            '/directions/files' => w == null ? null : (w, 'A/B: "x"'),
            '/directions/fare' => w == null ? null : (w, 'x', delhi),
            '/offline/trip' => TripAsk(line: w?.line ?? const []),
            '/offline/take' => 'yfgo://x',
            '/search/picture' => '${Folder.root.path}/none.png',
            '/tickets/add' => ('Rajiv Chowk', delhi),
            '/tickets/show' => const Ticket(id: 'x', name: 'T', code: 'c'),
            '/arrow' || '/place' || '/place/share' || '/place/street' || '/wake' || '/departures' => p,
            '/bikes' || '/saved/choose' || '/parking' || '/trips/country' || '/near/x1' => p,
            _ => null,
          };
        }

        Future<void> step(String what, Future<void> Function() f) async {
          done.add(what);
          try {
            await f();
            await settle(t, rounds: 2);
          } on Object catch (e, s) {
            fault(e, s);
          }
          final x = t.takeException();
          if (x != null) fault(x as Object, null);
        }

        Offset spot() => Offset(4 + dice.nextDouble() * (size.width - 8), 4 + dice.nextDouble() * (size.height - 8));
        const typed = [
          '',
          ' ',
          "'; -- \"",
          '0',
          '-1',
          '999999999999999999999',
          '28.6, 77.2',
          '91,181',
          'कॉफी',
          '👍🏽',
          '\n\n',
          '%%%',
          '../..',
        ];

        for (final r in routes) {
          where = r;
          done.clear();
          final give = given(r);
          await step(
            'open${give == null ? '' : ' with ${give is Spot ? give.kind : give.runtimeType}'}',
            () async => unawaited(router.push(r, extra: give)),
          );
          for (var i = 0; i < steps; i++) {
            final fields = find.byType(EditableText).hitTestable();
            final n = dice.nextInt(20);
            if (n < 4 && fields.evaluate().isNotEmpty) {
              final x = typed[dice.nextInt(typed.length)];
              await step('type "${x.trim()}"', () async {
                await t.enterText(fields.at(dice.nextInt(fields.evaluate().length)), x);
                if (dice.nextBool()) await t.testTextInput.receiveAction(TextInputAction.done);
              });
            } else if (n < 13) {
              // What can be pressed is pressed more often than an empty spot.
              final all = find.byWidgetPredicate((w) => w is GestureDetector && w.onTap != null).hitTestable();
              final many = all.evaluate().length,
                  p = many == 0 || n < 5 ? spot() : t.getCenter(all.at(dice.nextInt(many)));
              final twice = dice.nextInt(3) == 0;
              await step('${twice ? 'double ' : ''}press ${p.dx.round()},${p.dy.round()}', () async {
                await t.tapAt(p);
                if (twice) {
                  await t.pump(const Duration(milliseconds: 30));
                  await t.tapAt(p);
                }
              });
            } else if (n < 14) {
              final p = spot();
              await step('hold ${p.dx.round()},${p.dy.round()}', () => t.longPressAt(p));
            } else if (n < 18) {
              final p = spot(), by = Offset((dice.nextDouble() - 0.5) * 300, (dice.nextDouble() - 0.5) * 900);
              await step('pull ${p.dx.round()},${p.dy.round()} by $by', () => t.flingFrom(p, by, 1200));
            } else if (n == 18) {
              await step('two fingers', () async {
                final a = await t.startGesture(size.center(Offset.zero), kind: PointerDeviceKind.touch);
                final b = await t.startGesture(size.center(const Offset(40, 0)));
                await b.moveBy(const Offset(60, 30));
                await a.up();
                await b.up();
              });
            } else {
              await step('back', () async => t.binding.handlePopRoute());
            }
          }
          await step('home', () async => router.go('/'));
        }
        where = 'the end';
        await step('close', () => t.pumpWidget(const SizedBox()));
        // What still waits for a slow server ends too, one question after the other.
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(seconds: 30));
          await settle(t, rounds: 2);
        }
      }, fault);
      FlutterError.onError = old;
      if (wrong.isNotEmpty) fail('${wrong.length} faults with BREAK=$seed:\n\n${wrong.values.join('\n\n')}');
    }, timeout: const Timeout(Duration(minutes: 12)));
  }
}
