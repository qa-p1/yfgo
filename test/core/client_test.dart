import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yfgo/core/clock.dart';
import 'package:yfgo/core/errors.dart';
import 'package:yfgo/core/folder.dart';
import 'package:yfgo/core/net/asked.dart';
import 'package:yfgo/core/net/client.dart';

import '../net.dart';

void main() {
  late Directory d;
  setUp(() async => d = await Directory.systemTemp.createTemp());
  tearDown(() {
    Clock.now = DateTime.now;
    d.deleteSync(recursive: true);
  });
  final u = Uri.parse('https://a.b/c');

  test('the same question twice in its keep time asks once', () async {
    final net = FakeNet({'a.b/': 'hello'}), c = net.client(d);
    Future<Answer> ask() => c.get(u, why: Why.map, keep: const Duration(hours: 1));
    final two = await Future.wait([ask(), ask()]).timeout(const Duration(seconds: 3));
    expect(two.map((a) => a.text), ['hello', 'hello']);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await ask()).kept, isTrue);
    expect(net.asked.length, 1);
    // Old: asked again. Without a connection the old one is still given.
    Clock.now = () => DateTime.now().add(const Duration(hours: 2));
    net.dead = true;
    expect((await ask()).text, 'hello');
  });

  test('"Only offline" throws before anything is asked', () async {
    final net = FakeNet({'a.b/': 'hello'})..offline = true, c = net.client(d);
    await expectLater(c.get(u, why: Why.map), throwsA(isA<OnlyOffline>()));
    await expectLater(c.get(u, why: Why.map, keep: const Duration(days: 1)), throwsA(isA<OnlyOffline>()));
    expect(net.asked, isEmpty);
  });

  test('what was switched off is not asked, and the rest goes on', () async {
    final net = FakeNet({'a.b/': 'hello'});
    final c = YfClient(offline: () => false, off: (why) => why == Why.review, make: net.http, folder: d);
    await expectLater(c.get(u, why: Why.review), throwsA(isA<SwitchedOff>()));
    expect(net.asked, isEmpty);
    expect((await c.get(u, why: Why.map)).text, 'hello');
  });

  test('who was asked today is written down and read again', () async {
    final net = FakeNet({'a.b/': 'hello'}), one = net.client(d), two = net.client(d);
    await one.get(u, why: Why.map);
    await one.get(u, why: Why.map);
    final kept = AskedDays.read(jsonDecode(jsonEncode(AskedDays.write(one.asked.value))) as Map<String, Object?>);
    await two.get(u, why: Why.map);
    two.askedBefore(kept);
    expect((two.asked.value.single.host, two.asked.value.single.times), ('a.b', 3));
    await two.get(u, why: Why.map);
    expect(two.asked.value.single.times, 4);
  });

  test('what nobody wants any more leaves the row, and what is seen comes at once', () async {
    final net = FakeNet({'a.b/': 'x'})..wait = const Duration(milliseconds: 200), c = net.client(d);
    final left = Completer<void>();
    Future<Answer> piece(int n, [Future<void>? gone]) =>
        c.get(Uri.parse('https://a.b/$n'), why: Why.layer, keep: const Duration(days: 1), cancelled: gone);
    final old = [for (var n = 0; n < 60; n++) piece(n, left.future).then((_) => 1, onError: (_) => 0)];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final watch = Stopwatch()..start();
    left.complete();
    await Future.wait([for (var n = 100; n < 106; n++) piece(n)]);
    // In a row of six at once, the sixty would have taken two seconds.
    expect(watch.elapsedMilliseconds, lessThan(1200));
    expect(await Future.wait(old), everyElement(0));
    expect(net.asked.where((a) => int.parse(a.uri.pathSegments.last) < 60).length, lessThanOrEqualTo(6));
    // No place in the row was lost.
    await Future.wait([for (var n = 200; n < 230; n++) piece(n)]).timeout(const Duration(seconds: 5));
  });

  test('one that gives up does not take it from the others', () async {
    final net = FakeNet({'a.b/': 'x'})..wait = const Duration(milliseconds: 100), c = net.client(d);
    final gone = Completer<void>();
    Future<Answer> ask([Future<void>? stop]) =>
        c.get(u, why: Why.layer, keep: const Duration(days: 1), cancelled: stop);
    final one = ask(gone.future), two = ask(Completer<void>().future), three = ask();
    unawaited(expectLater(one, throwsA(isA<AppFailure>().having((e) => e.code, 'code', 'stopped'))));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gone.complete();
    expect([(await two).text, (await three).text], ['x', 'x']);
    expect(net.asked.length, 1);
    // All gave up, and somebody comes back: it is asked anew.
    final last = Completer<void>();
    final v = Uri.parse('https://a.b/v');
    final four = c.get(v, why: Why.layer, keep: const Duration(days: 1), cancelled: last.future);
    unawaited(expectLater(four, throwsA(isA<AppFailure>())));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    last.complete();
    await Future<void>.delayed(Duration.zero);
    expect((await c.get(v, why: Why.layer, keep: const Duration(days: 1))).text, 'x');
  });

  test('a server that wants a long pause is said at once, and a short one is waited for', () async {
    var n = 0;
    final net = FakeNet({
      'a.b/long': (FakeAsk _) => (503, <int>[], {'retry-after': '90'}),
      'b.b/short': (FakeAsk _) => n++ == 0 ? (503, <int>[], {'retry-after': '1'}) : 'x',
    });
    final c = net.client(d);
    expect((await c.get(Uri.parse('https://a.b/long'), why: Why.map)).status, 503);
    final watch = Stopwatch()..start();
    await expectLater(
      c.get(Uri.parse('https://a.b/long'), why: Why.map),
      throwsA(isA<AppFailure>().having((e) => e.code, 'code', 'busy')),
    );
    expect(watch.elapsedMilliseconds, lessThan(500));
    final v = Uri.parse('https://b.b/short');
    await c.get(v, why: Why.map);
    expect((await c.get(v, why: Why.map)).text, 'x');
    // Who leaves while it waits does not keep the place.
    n = 0;
    await c.get(v, why: Why.map);
    final gone = Completer<void>(), left = c.get(v, why: Why.map, cancelled: gone.future);
    unawaited(expectLater(left, throwsA(isA<AppFailure>().having((e) => e.code, 'code', 'stopped'))));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gone.complete();
    expect((await c.get(v, why: Why.map).timeout(const Duration(seconds: 3))).text, 'x');
  });

  test('what is kept has an end, and the page of a Wi-Fi is not kept', () async {
    final net = FakeNet({
      'a.b/': List<int>.filled(10000, 7),
      'c.b/': (FakeAsk _) => (200, utf8.encode('<html>Sign in</html>'), {'content-type': 'text/html'}),
    });
    final c = net.client(d);
    Future<Answer> piece(int n) => c.get(Uri.parse('https://a.b/$n'), why: Why.layer, keep: const Duration(days: 9));
    for (var n = 0; n < 10; n++) {
      await piece(n);
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    bool ready() => d.listSync().where((f) => !f.path.endsWith('.new')).length == 10;
    for (var i = 0; i < 100 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
    await c.tidy(60000);
    expect(d.listSync().length, inInclusiveRange(3, 5));
    expect((await piece(9)).kept, isTrue, reason: 'the newest stays');
    expect((await piece(0)).kept, isFalse, reason: 'the oldest went');
    final page = Uri.parse('https://c.b/x');
    await c.get(page, why: Why.layer, keep: const Duration(days: 9));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await c.get(page, why: Why.layer, keep: const Duration(days: 9))).kept, isFalse);
  });

  test('a file that is written many times at once is whole, and holds the last', () async {
    final f = File('${d.path}/some/one.json');
    await Future.wait([for (var i = 0; i < 40; i++) Folder.write(f, utf8.encode('$i' * 2000))]);
    expect(await f.readAsString(), '39' * 2000);
    expect(f.parent.listSync(), hasLength(1));
    // Taken away while it is written: it does not come back.
    for (var i = 0; i < 5; i++) {
      Folder.write(f, utf8.encode('$i')).ignore();
    }
    await Folder.remove(f);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(f.parent.listSync(), isEmpty);
    await Folder.write(f, utf8.encode('new'));
    expect(await f.readAsString(), 'new');
  });

  test('a redirect that is not followed says where it leads', () async {
    final net = FakeNet({
      'a.b/': (302, <int>[], {'location': 'https://x.y/z'}),
    });
    final a = await net.client(d).get(u, why: Why.link, follow: false);
    expect(a.headers['location'], 'https://x.y/z');
  });

  test('what is given up while the way to the server is still being opened is never sent', () async {
    final net = FakeNet({'a.b/': 'hello'})..connect = const Duration(milliseconds: 60);
    final c = net.client(d), gone = Completer<void>();
    final a = c.get(u, why: Why.map, cancelled: gone.future);
    a.ignore();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    gone.complete();
    await expectLater(a, throwsA(predicate((Object e) => e is AppFailure && e.stopped)));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(net.asked, isEmpty, reason: 'it would take the place of something that is on the screen');
  });

  test('a small thing that was sent comes in whole, and its line stays open for the next one', () async {
    final net = FakeNet({'a.b/': 'hello'})..wait = const Duration(milliseconds: 60);
    final c = net.client(d), gone = Completer<void>();
    final a = c.get(u, why: Why.map, cancelled: gone.future, finish: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gone.complete();
    expect((await a).text, 'hello');
    expect(net.aborted, 0);
    // Without that word it ends at once: a large file is not loaded for nobody.
    final stop = Completer<void>(), b = c.get(u, why: Why.map, cancelled: stop.future);
    b.ignore();
    net.wait = const Duration(milliseconds: 400); // and this server wants a tenth of a second between two questions
    await Future<void>.delayed(const Duration(milliseconds: 200));
    stop.complete();
    await expectLater(b, throwsA(predicate((Object e) => e is AppFailure && e.stopped)));
    expect(net.aborted, 1);
  });

  test('one service that is down is not called "no connection" while others answer', () async {
    final net = FakeNet({'maps.example/': 'here'}), c = net.client(d);
    addTearDown(c.close);
    Future<String> say(String host) async {
      try {
        await c.get(Uri.parse('https://$host/x'), why: Why.map);
        return '';
      } on AppFailure catch (e) {
        expect(e.code, 'net');
        return e.say;
      }
    }

    net.answers['weather.example/'] = (FakeAsk _) => throw const SocketException('refused');
    expect(await say('weather.example'), startsWith('No connection.'), reason: 'nobody has answered yet');
    expect(await say('maps.example'), '');
    expect(await say('weather.example'), startsWith('This service does not answer now.'));
    net.dead = true;
    expect(await say('maps.example'), startsWith('No connection.'), reason: 'the one that answered is gone too');
  });

  test('a line that the server closed while it was quiet is opened again at once', () async {
    final net = FakeNet({'a.b/': 'hello'})..stale = 1, c = net.client(d);
    expect((await c.get(u, why: Why.map)).text, 'hello');
    // Something that is sent is never sent twice.
    net.stale = 1;
    await expectLater(c.send('POST', u, why: Why.fix, body: [1]), throwsA(isA<AppFailure>()));
    expect(net.asked.length, 1);
  });
}
